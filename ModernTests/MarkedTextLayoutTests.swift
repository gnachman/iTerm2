//
//  MarkedTextLayoutTests.swift
//  ModernTests
//
//  Where both renderers put an input method's marked text: into the cells starting at the
//  cursor, wrapping at the end of the row without splitting a double-width character, and laid
//  out as committed text would be on that row.
//

import XCTest
@testable import iTerm2SharedARC

final class MarkedTextLayoutTests: XCTestCase {
    private func row(_ text: String, width: Int32 = 10) -> MutableScreenCharArray {
        var cells = [screen_char_t](repeating: screen_char_t(), count: Int(width))
        // "-" is the right half of a double-width character and "|" a DWL_SPACER, as text() shows them.
        for (i, u) in text.unicodeScalars.enumerated() where i < Int(width) {
            switch u {
            case "-":
                ScreenCharSetDWC_RIGHT(&cells[i])
            case "|":
                ScreenCharSetDWL_SPACER(&cells[i])
            default:
                cells[i].code = unichar(u.value)
            }
        }
        let line = cells.withUnsafeBufferPointer { b in
            ScreenCharArray(copyOfLine: b.baseAddress!, length: width, continuation: screen_char_t())
        }
        guard let result = line.mutableCopy() as? MutableScreenCharArray else {
            it_fatalError("not mutable")
        }
        return result
    }

    private func layout(_ text: String,
                        selected: Int32? = nil,
                        start: VT100GridCoord,
                        width: Int32 = 10,
                        rows: [Int32: ScreenCharArray] = [:]) -> MarkedTextLayout {
        return MarkedTextLayout(string: text,
                                selectedLocation: selected ?? Int32((text as NSString).length),
                                start: start,
                                gridWidth: width,
                                ambiguousIsDoubleWidth: false,
                                normalization: .none,
                                unicodeVersion: 9,
                                softAlternateScreen: false,
                                baseLine: { rows[$0] })
    }

    private func text(_ sca: ScreenCharArray?) -> String {
        guard let sca else {
            return "nil"
        }
        return withExtendedLifetime(sca) {
            (0..<Int(sca.length)).map { i -> String in
                let c = sca.line[i]
                if ScreenCharIsDWL_SPACER(c) {
                    return "|"
                }
                if ScreenCharIsDWC_RIGHT(c) {
                    return "-"
                }
                return c.code == 0 ? "." : String(UnicodeScalar(c.code)!)
            }.joined()
        }
    }

    private func cell(_ sca: ScreenCharArray?, _ x: Int) -> screen_char_t {
        guard let sca else {
            XCTFail("No row")
            return screen_char_t()
        }
        return withExtendedLifetime(sca) { sca.line[x] }
    }

    func testMarkedTextGoesAtTheCursorOverTheRow() {
        let l = layout("xy", start: VT100GridCoordMake(2, 3), rows: [3: row("abcdef")])
        XCTAssertEqual(l.firstRow, 3)
        XCTAssertEqual(l.lastRow, 3)
        XCTAssertEqual(text(l.line(onRow: 3)), "abxyef....")
        XCTAssertEqual(l.markedRange.start.x, 2)
        XCTAssertEqual(l.markedRange.end.x, 4)
        // The insertion point is after the text unless the input method says otherwise.
        XCTAssertEqual(l.cursorCoord.x, 4)
        XCTAssertEqual(l.cursorCoord.y, 3)
        XCTAssertEqual(l.visualCursorCoord.x, 4)
    }

    func testMarkedTextIsStyled() {
        let l = layout("x", start: VT100GridCoordMake(0, 0))
        let c = cell(l.line(onRow: 0), 0)
        XCTAssertEqual(c.underline, 1)
        XCTAssertEqual(c.foregroundColorMode, ColorModeAlternate.rawValue)
        XCTAssertEqual(c.foregroundColor, UInt32(ALTSEM_DEFAULT))
        XCTAssertEqual(c.backgroundColor, UInt32(ALTSEM_DEFAULT))
    }

    func testInsertionPointInsideTheText() {
        let l = layout("xyz", selected: 1, start: VT100GridCoordMake(2, 0))
        XCTAssertEqual(l.cursorCoord.x, 3)
    }

    func testMarkedTextWrapsAtTheEndOfTheRow() {
        let l = layout("wxyz", start: VT100GridCoordMake(8, 0), rows: [2: row("abc")])
        XCTAssertEqual(l.firstRow, 0)
        XCTAssertEqual(l.lastRow, 1)
        XCTAssertEqual(text(l.line(onRow: 0)), "........wx")
        XCTAssertEqual(text(l.line(onRow: 1)), "yz........")
        XCTAssertEqual(l.cursorCoord.x, 2)
        XCTAssertEqual(l.cursorCoord.y, 1)
        // Other rows are drawn as they are.
        XCTAssertNil(l.line(onRow: 2))
    }

    // A double-width character that would start in the last column moves to the next row, and
    // the cell it skips is blank rather than showing what was there.
    func testDoubleWidthCharacterIsNotSplit() {
        let l = layout("x中", start: VT100GridCoordMake(8, 0), rows: [0: row("abcdefghij")])
        XCTAssertEqual(text(l.line(onRow: 0)), "abcdefghx.")
        XCTAssertEqual(cell(l.line(onRow: 0), 9).underline, 0)
        XCTAssertEqual(text(l.line(onRow: 1)), "中-........")
        XCTAssertEqual(l.cursorCoord.x, 2)
        XCTAssertEqual(l.cursorCoord.y, 1)
    }

    // On a one-column row a double-width character can never fit. It's cut off rather than
    // wrapping forever.
    func testDoubleWidthCharacterInOneColumn() {
        let l = layout("中a", start: VT100GridCoordMake(0, 0), width: 1)
        XCTAssertEqual(l.firstRow, 0)
        XCTAssertEqual(l.lastRow, 1)
        XCTAssertEqual(text(l.line(onRow: 0)), "中")
        XCTAssertEqual(text(l.line(onRow: 1)), "a")
    }

    // A cursor at the right edge (after the last column) starts marked text on the next row.
    func testCursorPastTheLastColumn() {
        let l = layout("x", start: VT100GridCoordMake(10, 0))
        XCTAssertEqual(l.firstRow, 1)
        XCTAssertEqual(text(l.line(onRow: 1)), "x.........")
    }

    func testRowsAreAtLeastAsWideAsTheGrid() {
        let short = ScreenCharArray(copyOfLine: [screen_char_t()], length: 1, continuation: screen_char_t())
        let l = layout("x", start: VT100GridCoordMake(0, 0), rows: [0: short])
        XCTAssertEqual(l.line(onRow: 0)?.length, 10)
    }

    func testEmptyMarkedTextCoversNoRows() {
        let l = layout("", start: VT100GridCoordMake(3, 2))
        XCTAssertGreaterThan(l.firstRow, l.lastRow)
        XCTAssertNil(l.line(onRow: 2))
        XCTAssertEqual(l.cursorCoord.x, 3)
        XCTAssertEqual(l.cursorCoord.y, 2)
    }

    private func doubleWidthRow(_ text: String = "") -> MutableScreenCharArray {
        let result = row(text)
        var metadata = iTermMetadata()
        iTermMetadataInit(&metadata, 0, false, nil, .doubleWidth)
        result.setMetadata(metadata)
        return result
    }

    // On a DECDWL row each cell is followed by a DWL_SPACER, as committed text would be, and the
    // text wraps at half the width.
    func testDoubleWidthLine() {
        let l = layout("abcd", start: VT100GridCoordMake(4, 0), rows: [0: doubleWidthRow(), 1: doubleWidthRow()])
        XCTAssertEqual(text(l.line(onRow: 0)), "....a|b|c|")
        XCTAssertEqual(text(l.line(onRow: 1)), "d|........")
        XCTAssertEqual(l.cursorCoord.x, 2)
        XCTAssertEqual(l.cursorCoord.y, 1)
        XCTAssertEqual(l.markedRange.end.x, 2)
        XCTAssertEqual(l.line(onRow: 0)?.metadata.lineAttribute, .doubleWidth)
    }

    // A row marked text wraps onto keeps its own line attribute.
    func testDoubleWidthLineWrapsOntoSingleWidthLine() {
        let l = layout("abcd", start: VT100GridCoordMake(6, 0), rows: [0: doubleWidthRow()])
        XCTAssertEqual(text(l.line(onRow: 0)), "......a|b|")
        XCTAssertEqual(text(l.line(onRow: 1)), "cd........")
    }

    // A double-width character on a DECDWL row takes four cells.
    func testDoubleWidthCharacterOnDoubleWidthLine() {
        let l = layout("中", start: VT100GridCoordMake(8, 0), rows: [0: doubleWidthRow(), 1: doubleWidthRow()])
        XCTAssertEqual(text(l.line(onRow: 0)), "..........")
        XCTAssertEqual(text(l.line(onRow: 1)), "中|-|......")
    }

    // The underline color and so on of the cells under marked text don't apply to it.
    func testExternalAttributesUnderMarkedTextAreCleared() {
        let base = row("abcd")
        let index = iTermExternalAttributeIndex()
        var red = VT100TerminalColorValue()
        red.red = 255
        red.mode = ColorMode24bit
        let attribute = iTermExternalAttribute(underlineColor: red, url: nil, blockIDList: "block", controlCode: nil)
        index.setAttributes(attribute, at: 0, count: 4)
        base.setExternalAttributesIndex(index)
        let l = layout("x", start: VT100GridCoordMake(1, 0), rows: [0: base])
        guard let line = l.line(onRow: 0), let result = line.eaIndex else {
            XCTFail("No external attributes")
            return
        }
        XCTAssertTrue(result.attribute(at: 0)?.hasUnderlineColor ?? false)
        XCTAssertFalse(result.attribute(at: 1)?.hasUnderlineColor ?? false)
        // The block describes the row, so it stays.
        XCTAssertEqual(result.attribute(at: 1)?.blockIDList, "block")
        // The base row's index isn't changed.
        XCTAssertTrue(index.attribute(at: 1)?.hasUnderlineColor ?? false)
    }

    // On a row with right-to-left text, the row's bidi info is worked out again with the marked
    // text in it, so left-to-right marked text isn't drawn backwards, and the insertion point
    // follows it.
    func testBidiInfoIncludesMarkedText() {
        let base = row("ab שלוםשל", width: 20)
        base.bidiInfo = BidiDisplayInfoObjc(base, paddedTo: 20)
        XCTAssertNotNil(base.bidiInfo)
        let l = layout("xyz", start: VT100GridCoordMake(3, 0), width: 20, rows: [0: base])
        guard let line = l.line(onRow: 0), let bidiInfo = line.bidiInfo else {
            XCTFail("No bidi info")
            return
        }
        XCTAssertEqual(text(line), "ab xyzםשל...........")
        XCTAssertEqual(bidiInfo.visualForLogical(3), 3)
        XCTAssertEqual(bidiInfo.visualForLogical(4), 4)
        XCTAssertEqual(bidiInfo.visualForLogical(5), 5)
        XCTAssertEqual(l.cursorCoord.x, 6)
        XCTAssertEqual(l.visualCursorCoord.x, 6)
    }

    // Rows without bidi info don't get any.
    func testNoBidiInfoOnLeftToRightRow() {
        let l = layout("שלום", start: VT100GridCoordMake(0, 0), rows: [0: row("ab")])
        XCTAssertNil(l.line(onRow: 0)?.bidiInfo)
    }

    func testInsertionPointAfterRightToLeftText() {
        let base = row("שלום", width: 10)
        let info = BidiDisplayInfoObjc(base, paddedTo: 10)
        XCTAssertNotNil(info)
        // After the last Hebrew letter (logical 3, drawn leftmost of the word), the insertion
        // point is on its left.
        let visualOfLast = info?.visualForLogical(3) ?? -1
        XCTAssertEqual(MarkedTextLayout.visualColumn(forInsertionPoint: 4, bidiInfo: info, width: 10), visualOfLast)
        XCTAssertEqual(MarkedTextLayout.visualColumn(forInsertionPoint: 4, bidiInfo: nil, width: 10), 4)
    }

    // Marked text over the left half of a double-width character blanks its right half, as
    // committing it would, so the marked character isn't drawn double width.
    func testRightHalfOfCoveredCharacterIsBlanked() {
        let base = row("a中-b")
        base.mutableLine[2].backgroundColor = 3
        let l = layout("n", start: VT100GridCoordMake(1, 0), rows: [0: base])
        XCTAssertEqual(text(l.line(onRow: 0)), "an.b......")
        // It keeps its colors.
        XCTAssertEqual(cell(l.line(onRow: 0), 2).backgroundColor, 3)
    }

    // Marked text over the right half of a double-width character blanks its left half.
    func testLeftHalfOfCoveredCharacterIsBlanked() {
        let l = layout("n", start: VT100GridCoordMake(2, 0), rows: [0: row("a中-b")])
        XCTAssertEqual(text(l.line(onRow: 0)), "a.nb......")
    }

    func testHalvesOfCoveredCharacterAreBlankedOnDoubleWidthLine() {
        let right = doubleWidthRow("中|-|b|")
        let l1 = layout("n", start: VT100GridCoordMake(0, 0), rows: [0: right])
        XCTAssertEqual(text(l1.line(onRow: 0)), "n|.|b|....")

        let left = doubleWidthRow("中|-|b|")
        let l2 = layout("n", start: VT100GridCoordMake(2, 0), rows: [0: left])
        XCTAssertEqual(text(l2.line(onRow: 0)), ".|n|b|....")
    }

    // A uniform index can't be changed, so the marked row gets a new one.
    func testExternalAttributesFromUniformIndex() {
        let base = row("abcd")
        var red = VT100TerminalColorValue()
        red.red = 255
        red.mode = ColorMode24bit
        let attribute = iTermExternalAttribute(underlineColor: red, url: nil, blockIDList: nil, controlCode: nil)
        base.setExternalAttributesIndex(iTermUniformExternalAttributes.withAttribute(attribute))
        let l = layout("x", start: VT100GridCoordMake(1, 0), rows: [0: base])
        guard let result = l.line(onRow: 0)?.eaIndex else {
            XCTFail("No external attributes")
            return
        }
        XCTAssertTrue(result.attribute(at: 0)?.hasUnderlineColor ?? false)
        XCTAssertFalse(result.attribute(at: 1)?.hasUnderlineColor ?? false)
        XCTAssertTrue(result.attribute(at: 2)?.hasUnderlineColor ?? false)
    }
}
