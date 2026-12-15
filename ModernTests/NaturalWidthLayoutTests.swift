//
//  NaturalWidthLayoutTests.swift
//  ModernTests
//
//  A row's complex-script words are laid out at the width Core Text gives them, each starting at
//  its own first cell. Expected positions come from Core Text itself, so the tests don't depend on
//  the exact metrics of the installed Devanagari font.
//

import XCTest
@testable import iTerm2SharedARC

final class NaturalWidthLayoutTests: XCTestCase {
    private let font = NSFont(name: "Menlo", size: 11)!
    private lazy var cellWidth: CGFloat = ("M" as NSString).size(withAttributes: [.font: font]).width

    private func cells(_ s: String) -> [screen_char_t] {
        let nsString = s as NSString
        let capacity = max(nsString.length * 2 + 1, 4)
        var buffer = [screen_char_t](repeating: screen_char_t(), count: capacity)
        var len = Int32(0)
        var foundDwc: ObjCBool = false
        var rtlFound: ObjCBool = false
        buffer.withUnsafeMutableBufferPointer { b in
            StringToScreenChars(s, b.baseAddress!, screen_char_t(), screen_char_t(), &len, false, nil,
                                &foundDwc, .none, 9, false, &rtlFound)
        }
        return Array(buffer[0..<Int(len)])
    }

    // The complex range's text as the attributed-string builder hands it to Core Text: one string,
    // each character drawn in its own cell except a spacing mark, which is drawn in its base's.
    private func shapedText(_ line: [screen_char_t]) -> (string: String, helper: iTermCoreTextLineRenderingHelper)? {
        let range = line.withUnsafeBufferPointer { b in
            ComplexShapingDetector.rangeOfCellsNeedingShaping(line: b.baseAddress!, width: Int32(b.count))
        }
        guard range.location != NSNotFound else {
            return nil
        }
        var string = ""
        var drawInCell = [Int32]()
        var baseCell = Int32(range.location)
        for i in range.location..<NSMaxRange(range) {
            var c = line[i]
            let s = ScreenCharToStr(&c)!
            let isMark = c.complexChar != 0 && ComplexCharCodeIsSpacingCombiningMark(c.code)
            if !isMark {
                baseCell = Int32(i)
            }
            string += s
            drawInCell += [Int32](repeating: baseCell, count: (s as NSString).length)
        }
        let attributed = NSAttributedString(string: string, attributes: [.font: font])
        let ctLine = CTLineCreateWithAttributedString(attributed)
        let data = drawInCell.withUnsafeBufferPointer { Data(buffer: $0) } as NSData
        let helper = iTermCoreTextLineRenderingHelper(line: ctLine, string: string, drawInCellIndex: data as Data)
        return (string, helper)
    }

    private func geometry(_ line: [screen_char_t]) -> ColumnGeometry? {
        let helpers = shapedText(line).map { [$0.helper] } ?? []
        return line.withUnsafeBufferPointer { b in
            let range = ComplexShapingDetector.rangeOfCellsNeedingShaping(line: b.baseAddress!, width: Int32(b.count))
            return NaturalWidthLayout.geometry(line: b.baseAddress!,
                                               width: Int32(b.count),
                                               complexRange: range,
                                               cellWidth: cellWidth,
                                               renderingHelpers: helpers)
        }
    }

    // Core Text's x for a character of `string`, and its width, laid out on its own.
    private func offset(_ string: String, _ index: Int) -> CGFloat {
        let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font]))
        return CTLineGetOffsetForStringIndex(ctLine, index, nil)
    }

    private func width(_ string: String) -> CGFloat {
        let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font]))
        return CGFloat(CTLineGetTypographicBounds(ctLine, nil, nil, nil))
    }

    func testRowWithoutComplexScriptHasNoGeometry() {
        XCTAssertNil(geometry(cells("ls -la ~/src")))
    }

    // पूरब: पू (प with the mark ू) in cell 3, र in 4, ब in 5. Each cluster is drawn where Core
    // Text puts it, measured from the word's first cell, and the word's spare room is ब's.
    func testWordIsDrawnAtItsNaturalWidth() {
        let word = "पूरब"
        let line = cells("ab \(word) cd")
        XCTAssertEqual(line.count, 9, "a b space पू र ब space c d")
        XCTAssertLessThan(width(word), 3 * cellWidth, "precondition: the word is narrower than its cells")
        guard let geometry = geometry(line) else {
            return XCTFail("no geometry")
        }
        let w = cellWidth
        for c: Int32 in 0...3 {
            XCTAssertEqual(geometry.x(forColumn: c), CGFloat(c) * w, accuracy: 0.001, "column \(c) is before the word")
        }
        XCTAssertEqual(geometry.x(forColumn: 4) - 3 * w, offset(word, 2), accuracy: 0.01, "र")
        XCTAssertEqual(geometry.x(forColumn: 5) - 3 * w, offset(word, 3), accuracy: 0.01, "ब")
        for c: Int32 in 6...9 {
            XCTAssertEqual(geometry.x(forColumn: c), CGFloat(c) * w, accuracy: 0.001, "column \(c) is after the word")
        }
    }

    // Two words: the second starts at its own cell however narrow the first is drawn.
    func testEachWordStartsAtItsOwnCell() {
        let line = cells("पूरब पूरब")
        guard let geometry = geometry(line) else {
            return XCTFail("no geometry")
        }
        XCTAssertEqual(geometry.x(forColumn: 3), 3 * cellWidth, accuracy: 0.001, "the space")
        XCTAssertEqual(geometry.x(forColumn: 4), 4 * cellWidth, accuracy: 0.001, "the second word")
        XCTAssertEqual(geometry.x(forColumn: 5) - geometry.x(forColumn: 4),
                       geometry.x(forColumn: 1) - geometry.x(forColumn: 0), accuracy: 0.001,
                       "both words are laid out the same")
    }

    // क्षमा: Core Text draws क्ष as one glyph, so its two cells split the conjunct's width.
    func testConjunctCellsShareItsWidth() {
        let word = "क्षमा"
        let line = cells(word)
        XCTAssertEqual(line.count, 4, "क्, ष, म, ा")
        guard let geometry = geometry(line) else {
            return XCTFail("no geometry")
        }
        let conjunctEnd = offset(word, 3)  // म
        XCTAssertEqual(geometry.x(forColumn: 2), conjunctEnd, accuracy: 0.01, "म")
        XCTAssertEqual(geometry.x(forColumn: 1), conjunctEnd / 2, accuracy: 0.01, "ष's cell is half the conjunct")
    }

    // त्रि: Core Text draws the vowel sign ि before the conjunct त्र, so the three cells are one
    // group and share the cluster's width.
    func testPreBaseVowelSignSharesItsClustersWidth() {
        let word = "त्रि"
        let line = cells("\(word) x")
        XCTAssertEqual(line.count, 5, "त्, र, ि, space, x")
        guard let geometry = geometry(line) else {
            return XCTFail("no geometry")
        }
        let natural = width(word)
        XCTAssertEqual(geometry.x(forColumn: 1), natural / 3, accuracy: 0.01)
        XCTAssertEqual(geometry.x(forColumn: 2), 2 * natural / 3, accuracy: 0.01)
        XCTAssertEqual(geometry.x(forColumn: 3), 3 * cellWidth, accuracy: 0.001)
    }

    // आ is wider than a cell. With a blank cell after it, it takes the room it needs from that
    // cell, and the column after the blank one is where it always was.
    func testWideWordBorrowsBlankCells() {
        let natural = width("आ")
        XCTAssertGreaterThan(natural, cellWidth, "precondition: आ is wider than a cell")
        XCTAssertLessThan(natural, 2 * cellWidth)
        guard let geometry = geometry(cells("आ x")) else {
            return XCTFail("no geometry")
        }
        XCTAssertEqual(geometry.x(forColumn: 1), natural, accuracy: 0.01, "the blank cell starts after आ")
        XCTAssertEqual(geometry.x(forColumn: 2), 2 * cellWidth, accuracy: 0.001, "x is in its own cell")
    }

    // Without a blank cell to borrow, the word is drawn as before.
    func testWideWordWithoutRoomIsLeftAlone() {
        XCTAssertNil(geometry(cells("आx")))
    }

    // A wide word stays as before while a narrow word on the same row is still laid out.
    func testWordsThatDoNotFitDoNotAffectOthers() {
        guard let geometry = geometry(cells("आx पूरब")) else {
            return XCTFail("no geometry")
        }
        XCTAssertEqual(geometry.x(forColumn: 1), cellWidth, accuracy: 0.001, "आ is left alone")
        XCTAssertEqual(geometry.x(forColumn: 3), 3 * cellWidth, accuracy: 0.001)
        XCTAssertEqual(geometry.x(forColumn: 4) - 3 * cellWidth, offset("पूरब", 2), accuracy: 0.01, "र")
    }

    // Without shaped text for the words, nothing changes.
    func testNoShapedTextMeansNoGeometry() {
        let line = cells("पूरब")
        let result = line.withUnsafeBufferPointer { b in
            NaturalWidthLayout.geometry(line: b.baseAddress!,
                                        width: Int32(b.count),
                                        complexRange: NSRange(location: 0, length: b.count),
                                        cellWidth: cellWidth,
                                        renderingHelpers: [])
        }
        XCTAssertNil(result)
    }

    // MARK: - Cursor width

    // The cursor's edges in cells on a row of "ab" followed by blanks, with the given edges in
    // cells.
    private func cursorEdges(column: Int32, count: Int32 = 1, edges: [CGFloat], text: String = "ab") -> (left: CGFloat, right: CGFloat) {
        var line = cells(text)
        let width = edges.count - 1
        line += [screen_char_t](repeating: screen_char_t(), count: max(0, width - line.count))
        let geometry = ColumnGeometry(edges: edges.map { $0 * 7 }, cellWidth: 7)!
        let result = line.withUnsafeBufferPointer { b in
            NaturalWidthLayout.cursorEdges(column: column,
                                           count: count,
                                           line: b.baseAddress!,
                                           width: Int32(width),
                                           geometry: geometry,
                                           cellWidth: 7)
        }
        return (result.left / 7, result.right / 7)
    }

    private func cursorRight(column: Int32, count: Int32 = 1, edges: [CGFloat], text: String = "ab") -> CGFloat {
        return cursorEdges(column: column, count: count, edges: edges, text: text).right
    }

    func testCursorWithoutGeometryCoversItsCells() {
        let line = cells("ab")
        let result = line.withUnsafeBufferPointer { b in
            NaturalWidthLayout.cursorEdges(column: 1, count: 2, line: b.baseAddress!, width: 2, geometry: nil, cellWidth: 7)
        }
        XCTAssertEqual(result.left, 7)
        XCTAssertEqual(result.right, 21)
    }

    func testCursorOnTextCoversItsColumn() {
        // b is 0.6 cells wide, and so is a cursor on it.
        let edges = cursorEdges(column: 1, edges: [0, 1, 1.6, 3, 4])
        XCTAssertEqual(edges.left, 1, accuracy: 0.001)
        XCTAssertEqual(edges.right, 1.6, accuracy: 0.001)
    }

    // A word that took most of the blank cell after it leaves a sliver there; a cursor on it is
    // a whole cell wide, since the next blank cell has room.
    func testCursorOnNarrowedBlankIsACellWide() {
        XCTAssertEqual(cursorRight(column: 2, edges: [0, 1, 2.8, 3, 4, 5]), 3.8, accuracy: 0.001)
    }

    // But not so wide that it covers the next letter.
    func testCursorOnNarrowedBlankStopsAtText() {
        let edges = cursorEdges(column: 2, edges: [0, 1, 2.4, 3, 4], text: "ab c")
        XCTAssertEqual(edges.left, 2.4, accuracy: 0.001)
        XCTAssertEqual(edges.right, 3, accuracy: 0.001)
    }

    // A word that took nearly all of the blank before the next letter would leave a sliver of a
    // cursor, so it reaches back over the end of the word to stay visible.
    func testCursorOnNearlyFilledBlankHasMinimumWidth() {
        let edges = cursorEdges(column: 2, edges: [0, 1, 2.98, 3, 4], text: "ab c")
        XCTAssertEqual(edges.right, 3, accuracy: 0.001)
        XCTAssertEqual(edges.left, 3 - NaturalWidthLayout.minimumCursorFraction, accuracy: 0.001)
    }

    func testCursorOnFilledBlankHasMinimumWidth() {
        let edges = cursorEdges(column: 2, edges: [0, 1, 3, 3, 4], text: "ab c")
        XCTAssertEqual(edges.right, 3, accuracy: 0.001)
        XCTAssertEqual(edges.left, 3 - NaturalWidthLayout.minimumCursorFraction, accuracy: 0.001)
    }

    // The same when the filled blank is the row's last column.
    func testCursorOnFilledLastColumnHasMinimumWidth() {
        let edges = cursorEdges(column: 2, edges: [0, 1, 3, 3])
        XCTAssertEqual(edges.right, 3, accuracy: 0.001)
        XCTAssertEqual(edges.left, 3 - NaturalWidthLayout.minimumCursorFraction, accuracy: 0.001)
    }

    func testCursorPastTheTableIsACellWide() {
        XCTAssertEqual(cursorRight(column: 4, edges: [0, 1, 1.6, 3, 4]), 5, accuracy: 0.001)
    }
}
