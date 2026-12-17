//
//  ComplexShapingDetectorTests.swift
//  ModernTests
//
//  The GPU renderer shapes only the cells that need it: from the first to the last character in
//  a script whose shaping spans cells. Every other row keeps the per-cell path.
//

import XCTest
@testable import iTerm2SharedARC

final class ComplexShapingDetectorTests: XCTestCase {
    private func cells(_ s: String) -> [screen_char_t] {
        let nsString = s as NSString
        let capacity = max(nsString.length * 2 + 1, 4)
        var buffer = [screen_char_t](repeating: screen_char_t(), count: capacity)
        var len = Int32(0)
        var foundDwc: ObjCBool = false
        var rtlFound: ObjCBool = false
        buffer.withUnsafeMutableBufferPointer { b in
            StringToScreenChars(s, b.baseAddress!, screen_char_t(), screen_char_t(), &len, false, nil,
                                &foundDwc, .none, 9, false, iTermDefaultJoinCrossCellSpacingMarks(), &rtlFound)
        }
        return Array(buffer[0..<Int(len)])
    }

    private func range(_ line: [screen_char_t]) -> NSRange {
        return line.withUnsafeBufferPointer { b in
            ComplexShapingDetector.rangeOfCellsNeedingShaping(line: b.baseAddress!, width: Int32(b.count))
        }
    }

    func testASCIIRowNeedsNoShaping() {
        XCTAssertEqual(range(cells("ls -la ~/src && echo done")).location, NSNotFound)
    }

    func testOtherNonComplexScriptsNeedNoShaping() {
        // Latin with a combining mark, Greek, Cyrillic, CJK, Thai, and an emoji.
        XCTAssertEqual(range(cells("e\u{301} αβγ жзи 漢字 ภาษาไทย 👍")).location, NSNotFound)
    }

    // A prompt followed by Hindi: only the Hindi is shaped, from its first to its last cell.
    func testRangeCoversOnlyTheComplexScriptCells() {
        let line = cells("$ echo क्या हो")
        let r = range(line)
        XCTAssertEqual(r.location, 7, "starts at क")
        XCTAssertEqual(NSMaxRange(r), line.count, "ends with the last Devanagari cell")
    }

    // A cell holding several code points (here ा followed by ँ) is identified by its first one.
    func testCellWithSeveralCodePointsIsDetected() {
        let line = cells("ab जहाँ")
        let r = range(line)
        XCTAssertEqual(r.location, 3)
        XCTAssertEqual(NSMaxRange(r), line.count)
    }

    // A supplementary-plane Brahmic script: Kaithi KA + AA.
    func testSupplementaryBrahmicScriptIsDetected() {
        XCTAssertEqual(range(cells("x\u{1108D}\u{110B0}")).location, 1)
    }

    // A vowel sign whose base is not in a shaped script (the dotted circle ◌ that documentation
    // writes vowel signs on, or a no-break space): the range starts at the base, so the per-cell
    // path doesn't draw the sign with its base while the shaped range draws it again alone.
    func testRangeStartsAtTheBaseOfALeadingSpacingMark() {
        for base in ["\u{25CC}", "\u{00A0}"] {
            let line = cells("x \(base)\u{093E}")
            XCTAssertEqual(line.count, 4, "the vowel sign has its own cell")
            XCTAssertNotEqual(line[3].complexChar, 0)
            XCTAssertTrue(ComplexCharCodeIsSpacingCombiningMark(line[3].code))
            XCTAssertEqual(range(line).location, 2, "starts at the base, not the vowel sign")
        }
    }

    // A spacing mark in the first cell has no base to move back to.
    func testLeadingSpacingMarkInFirstCell() {
        let line = cells("\u{093E}")
        XCTAssertEqual(range(line).location, 0)
    }

    func testImageCellsAreSkipped() {
        var line = cells("ab")
        line[0].image = 1
        line[0].code = 0x0915
        XCTAssertEqual(range(line).location, NSNotFound)
    }

    // A spacing mark after the last cell that needs shaping joins the range even when its own
    // script doesn't need shaping: U+1CE1 is a Vedic tone in the Common script.
    func testRangeEndsAfterATrailingSpacingMark() {
        let line = cells("क\u{1CE1} x")
        XCTAssertTrue(ComplexCharCodeIsSpacingCombiningMark(line[1].code), "the tone has its own cell")
        XCTAssertFalse(iTermCodePointNeedsCrossCellShaping(0x1CE1))
        XCTAssertEqual(range(line), NSRange(location: 0, length: 2))
    }

    private func run(_ line: [screen_char_t], from index: Int32) -> NSRange {
        return line.withUnsafeBufferPointer { b in
            ComplexShapingDetector.rangeOfCellsShapingWithPredecessors(from: index,
                                                                       line: b.baseAddress!,
                                                                       limit: Int32(b.count))
        }
    }

    // The builder keeps a word in one string across a color change only between cells that
    // shape together.
    func testRunOfCellsShapingWithPredecessors() {
        let line = cells("a क्षमा b")
        XCTAssertEqual(line.count, 8, "a, space, क्, ष, म, ा, space, b")
        XCTAssertEqual(run(line, from: 0).location, NSNotFound, "the first cell has no predecessor")
        XCTAssertEqual(run(line, from: 2).location, NSNotFound, "क् follows a space")
        XCTAssertEqual(run(line, from: 3), NSRange(location: 3, length: 3), "ष, म and ा, ending at the space")
        XCTAssertEqual(run(line, from: 5), NSRange(location: 5, length: 1), "ा is a spacing mark")
        XCTAssertEqual(run(line, from: 6).location, NSNotFound, "a space ends the word")
        XCTAssertEqual(run(line, from: 7).location, NSNotFound)
    }

    func testRunStopsAtTheLimit() {
        let line = cells("क्षमा")
        let r = line.withUnsafeBufferPointer { b in
            ComplexShapingDetector.rangeOfCellsShapingWithPredecessors(from: 1, line: b.baseAddress!, limit: 2)
        }
        XCTAssertEqual(r, NSRange(location: 1, length: 1))
    }

    // A spacing mark is drawn with its base, whatever the base's script.
    func testSpacingMarkShapesWithAnyPredecessor() {
        let line = cells("\u{25CC}\u{093E}")
        XCTAssertEqual(run(line, from: 1), NSRange(location: 1, length: 1))
    }

    func testLatinCellsDoNotShapeTogether() {
        let line = cells("abc")
        XCTAssertEqual(run(line, from: 1).location, NSNotFound)
        XCTAssertEqual(run(line, from: 2).location, NSNotFound)
    }

    private func words(_ line: [screen_char_t]) -> [NSRange] {
        return line.withUnsafeBufferPointer { b in
            ComplexShapingDetector.wordRanges(line: b.baseAddress!, range: NSRange(location: 0, length: b.count))
        }
    }

    // A word starts at a complex-script cell and ends at a space, punctuation or another script.
    func testWordRanges() {
        let line = cells("ab क्षमा, व xक")
        XCTAssertEqual(line.count, 13, "a b space क् ष म ा , space व space x क")
        XCTAssertEqual(words(line), [NSRange(location: 3, length: 4),
                                     NSRange(location: 9, length: 1),
                                     NSRange(location: 12, length: 1)])
    }

    // A vowel sign written on a dotted circle, then a space and a letter: the letter is a word of
    // its own. (The vowel sign is a one-cell word whose glyph is drawn from the circle's cell,
    // which the natural-width layout leaves alone.)
    func testWordAfterSpacingMarkOnForeignBaseIsSeparate() {
        let line = cells("\u{25CC}\u{093E} क")
        XCTAssertEqual(words(line).last, NSRange(location: 3, length: 1))
    }

    // The table is generated from the Unicode data by tools/generate_nscharacterset.py.
    func testCodePointTable() {
        // Conjuncts or stacks through a virama or stacker.
        XCTAssertTrue(iTermCodePointNeedsCrossCellShaping(0x0915), "Devanagari")
        XCTAssertTrue(iTermCodePointNeedsCrossCellShaping(0x0B95), "Tamil")
        XCTAssertTrue(iTermCodePointNeedsCrossCellShaping(0x1780), "Khmer")
        XCTAssertTrue(iTermCodePointNeedsCrossCellShaping(0x1000), "Myanmar")
        XCTAssertTrue(iTermCodePointNeedsCrossCellShaping(0x1108D), "Kaithi")
        // Left-to-right cursive joining.
        XCTAssertTrue(iTermCodePointNeedsCrossCellShaping(0x1820), "Mongolian")
        XCTAssertTrue(iTermCodePointNeedsCrossCellShaping(0xA840), "Phags-pa")
        // Right-to-left scripts are shaped by the bidi path.
        XCTAssertFalse(iTermCodePointNeedsCrossCellShaping(0x0627), "Arabic")
        XCTAssertFalse(iTermCodePointNeedsCrossCellShaping(0x10A10), "Kharoshthi")
        // A cluster is one letter plus marks, which the per-cell path draws.
        XCTAssertFalse(iTermCodePointNeedsCrossCellShaping(0x0E01), "Thai")
        XCTAssertFalse(iTermCodePointNeedsCrossCellShaping(0x0F40), "Tibetan")
        XCTAssertFalse(iTermCodePointNeedsCrossCellShaping(0x1703), "Tagalog only has a killer, not a joiner")
        XCTAssertFalse(iTermCodePointNeedsCrossCellShaping(0x4E00), "CJK")
        XCTAssertFalse(iTermCodePointNeedsCrossCellShaping(0x41), "ASCII")
        XCTAssertEqual(iTermMinimumCrossCellShapingCodePoint, 0x0900,
                       "The detector rejects every single code point below this without a lookup")
    }
}
