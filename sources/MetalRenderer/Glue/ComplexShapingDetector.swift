//
//  ComplexShapingDetector.swift
//  iTerm2SharedARC
//
//  The GPU renderer draws most rows one cell at a time, which can't form a Devanagari conjunct
//  or any other shaping that spans cells. Rows that need it are drawn from Core Text-shaped
//  attributed strings instead, as bidi rows already are. This finds the cells that need it.
//

import Foundation

@objc(iTermComplexShapingDetector)
final class ComplexShapingDetector: NSObject {
    // The range from the first to the last cell holding a character from a script whose shaping
    // spans cells, or a range with location NSNotFound if there is none. Called for every row the
    // GPU renderer builds, which is every visible row of every frame unless the experimental row
    // output cache is on, so the common case of a row without such characters must stay cheap
    // (about 0.05 ms for a 250x80 screen of ASCII): a single code point below the first one that
    // needs shaping (U+0900, so all of ASCII, Latin, Greek, Cyrillic, Hebrew and Arabic) is
    // rejected with one comparison and never looked up. The last cell is found by scanning back
    // from the end, so the cells between the first and the last are never examined.
    @objc(rangeOfCellsNeedingShapingInLine:width:)
    static func rangeOfCellsNeedingShaping(line: UnsafePointer<screen_char_t>,
                                           width: Int32) -> NSRange {
        let count = Int(width)
        var first = 0
        while first < count && !cellNeedsShaping(line[first]) {
            first += 1
        }
        if first == count {
            return NSRange(location: NSNotFound, length: 0)
        }
        first = startIncludingBase(line: line, first: first)
        var last = count - 1
        while last > first && !cellNeedsShaping(line[last]) {
            last -= 1
        }
        last = endIncludingMarks(line: line, last: last, count: count)
        return NSRange(location: first, length: last - first + 1)
    }

    // The cells from `index` up to `limit` that each must be shaped in the same string as the cell
    // before them, or a range with location NSNotFound if the cell at `index` needn't be. A cell
    // must be when it and its predecessor both hold characters from a script whose shaping spans
    // cells, so splitting between them would break a conjunct, or when it is a spacing mark, which
    // is drawn with its base. The attributed-string builder uses this to keep a word in one string
    // across a change that only affects color, such as a selection edge or an SGR color change.
    // It returns the whole run so that a word with many such changes is examined once, each cell
    // classified once. Callers in hot loops test ScreenCharMayNeedCrossCellShaping(line[index])
    // first, which is NO for ordinary text.
    @objc(rangeOfCellsShapingWithPredecessorsFromIndex:line:limit:)
    static func rangeOfCellsShapingWithPredecessors(from index: Int32,
                                                    line: UnsafePointer<screen_char_t>,
                                                    limit: Int32) -> NSRange {
        let start = Int(index)
        let end = Int(limit)
        guard start > 0, start < end else {
            return NSRange(location: NSNotFound, length: 0)
        }
        var predecessorNeedsShaping = cellNeedsShaping(line[start - 1])
        var j = start
        while j < end {
            let c = line[j]
            let needsShaping = cellNeedsShaping(c)
            guard isSpacingCombiningMark(c) || (needsShaping && predecessorNeedsShaping) else {
                break
            }
            predecessorNeedsShaping = needsShaping
            j += 1
        }
        if j == start {
            return NSRange(location: NSNotFound, length: 0)
        }
        return NSRange(location: start, length: j - start)
    }

    // The complex-script words in `range`: each starts at a cell holding a character from a
    // script whose shaping spans cells and continues while each cell must be shaped with the one
    // before it (see rangeOfCellsShapingWithPredecessors). A space, punctuation, or a character in
    // another script ends a word.
    static func wordRanges(line: UnsafePointer<screen_char_t>, range: NSRange) -> [NSRange] {
        var result = [NSRange]()
        var i = range.location
        let end = NSMaxRange(range)
        while i < end {
            guard cellNeedsShaping(line[i]) else {
                i += 1
                continue
            }
            let rest = rangeOfCellsShapingWithPredecessors(from: Int32(i + 1), line: line, limit: Int32(end))
            let wordEnd = rest.location == NSNotFound ? i + 1 : NSMaxRange(rest)
            result.append(NSRange(location: i, length: wordEnd - i))
            i = wordEnd
        }
        return result
    }

    // A spacing mark in its own cell is drawn together with its base in the preceding cell. If
    // the range started at the mark, the base would stay on the per-cell path, which already
    // draws the mark with it, and the shaped range would draw the mark a second time, on its own
    // (◌ा, or a vowel sign after a no-break space). Start at the base instead; the builder then
    // draws the mark with it, or alone if the base can't host it, as before.
    private static func startIncludingBase(line: UnsafePointer<screen_char_t>, first: Int) -> Int {
        guard first > 0, isSpacingCombiningMark(line[first]) else {
            return first
        }
        if first > 1 && ScreenCharIsDWC_RIGHT(line[first - 1]) {
            return first - 2
        }
        return first - 1
    }

    // The same at the other end: a spacing mark after the last cell that needs shaping belongs
    // with that cell's character even if the mark's own script doesn't need shaping (some Vedic
    // signs are in the Inherited script). Left outside the range, the per-cell path wouldn't draw
    // the mark, because its predecessor hosts it, and the shaped range wouldn't either.
    private static func endIncludingMarks(line: UnsafePointer<screen_char_t>, last: Int, count: Int) -> Int {
        var end = last
        while end + 1 < count && (ScreenCharIsDWC_RIGHT(line[end + 1]) || isSpacingCombiningMark(line[end + 1])) {
            end += 1
        }
        return end
    }

    @inline(__always)
    private static func isSpacingCombiningMark(_ c: screen_char_t) -> Bool {
        return c.complexChar != 0 && ComplexCharCodeIsSpacingCombiningMark(c.code)
    }

    @inline(__always)
    private static func cellNeedsShaping(_ c: screen_char_t) -> Bool {
        if !ScreenCharMayNeedCrossCellShaping(c) {
            return false
        }
        let code = c.code
        let complex = c.complexChar != 0
        if c.image != 0 {
            return false
        }
        // A cell holding several code points is classified by its first one, its base letter.
        let codePoint = complex ? ComplexCharRegistry.instance.baseCharacter(complexCode: code) : UInt32(code)
        return iTermCodePointNeedsCrossCellShaping(codePoint)
    }
}
