//
//  NaturalWidthLayout.swift
//  iTerm2
//
//  Lays out a row's complex-script words at their natural width.
//
//  A Devanagari glyph can be anywhere from two thirds of a cell to more than one and a half cells
//  wide, so drawing each cluster at the start of its own cell leaves gaps in a word's headline and
//  makes narrow letters collide. Instead each complex-script word is drawn as Core Text lays it
//  out, starting at the word's first cell. A word narrower than its cells leaves the spare room
//  after its last letter, so the next word still starts at its own cell; a wider one may take room
//  from blank cells after it. The result is a ColumnGeometry for the row that gives each column the
//  x position where its glyphs are drawn, which both renderers share.
//
//  Only the row's complex-script words change. Every other column stays one cell wide, and a word
//  that can't be laid out this way (it overflows into text, or its glyphs aren't in order) is left
//  as before.
//

import Foundation

@objc(iTermNaturalWidthLayout)
final class NaturalWidthLayout: NSObject {
    // Within this distance, a word fits its cells.
    private static let tolerance: CGFloat = 0.01

    // The geometry that draws the row's complex-script words at their natural width, or nil if no
    // word on the row changes. `complexRange` is the row's range from
    // ComplexShapingDetector.rangeOfCellsNeedingShaping; a row without one has nothing to lay
    // out, so callers check it first and don't shape anything for such a row. `renderingHelpers`
    // hold the range's shaped attributed strings, built by the attributed-string builder exactly
    // as for drawing, so that the widths here are the widths drawn. The row must not have bidi
    // text or a double-width line attribute: display cells are taken to be logical cells.
    @objc(geometryForLine:width:complexRange:cellWidth:renderingHelpers:)
    static func geometry(line: UnsafePointer<screen_char_t>,
                         width: Int32,
                         complexRange: NSRange,
                         cellWidth: CGFloat,
                         renderingHelpers: [iTermCoreTextLineRenderingHelper]) -> ColumnGeometry? {
        guard complexRange.location != NSNotFound, cellWidth > 0, !renderingHelpers.isEmpty else {
            return nil
        }
        let words = ComplexShapingDetector.wordRanges(line: line, range: complexRange)
        guard !words.isEmpty else {
            return nil
        }
        // Each group's position in its own string's coordinates. A word is never split between
        // strings (the builder keeps it whole), so positions within a word are comparable.
        var groupsByCell = [Int32: (string: Int, group: CoreTextGlyphGroup)]()
        for (i, helper) in renderingHelpers.enumerated() {
            for group in helper.glyphGroups() {
                groupsByCell[group.anchorCell] = (i, group)
            }
        }

        var edges = (0...Int(width)).map { CGFloat($0) * cellWidth }
        var changed = false
        for word in words {
            if layOut(word: word,
                      line: line,
                      width: Int(width),
                      cellWidth: cellWidth,
                      groupsByCell: groupsByCell,
                      edges: &edges) {
                changed = true
            }
        }
        guard changed else {
            return nil
        }
        return ColumnGeometry(edges: edges, cellWidth: cellWidth)
    }

    // Sets the edges of the word's columns, and of any blank columns after it that it needs, from
    // its glyph groups. Returns false, leaving the edges alone, if the word can't be laid out.
    private static func layOut(word: NSRange,
                               line: UnsafePointer<screen_char_t>,
                               width: Int,
                               cellWidth: CGFloat,
                               groupsByCell: [Int32: (string: Int, group: CoreTextGlyphGroup)],
                               edges: inout [CGFloat]) -> Bool {
        let start = word.location
        let end = NSMaxRange(word)
        let entries = (start..<end).compactMap { groupsByCell[Int32($0)] }
        guard let first = entries.first,
              first.group.anchorCell == start,
              entries.allSatisfy({ $0.string == first.string }) else {
            DLog("Word \(word) has no glyph group at its first cell or spans strings")
            return false
        }
        let groups = entries.map { $0.group }
        // Each group's x relative to the word's start, and the word's natural width.
        let offsets = groups.map { $0.baseline - first.group.baseline }
        let naturalWidth = (groups.map { $0.maxExtent }.max() ?? 0) - first.group.baseline
        for i in 1..<max(1, offsets.count) where offsets[i] <= offsets[i - 1] {
            DLog("Word \(word) has glyph groups out of order: \(offsets)")
            return false
        }
        guard naturalWidth > 0 else {
            return false
        }

        // A word wider than its cells takes blank cells after it.
        var used = end - start
        while naturalWidth > CGFloat(used) * cellWidth + tolerance &&
                start + used < width &&
                isBlank(line[start + used]) {
            used += 1
        }
        guard naturalWidth <= CGFloat(used) * cellWidth + tolerance else {
            DLog("Word \(word) is \(naturalWidth) wide and has no room for it")
            return false
        }

        let origin = CGFloat(start) * cellWidth
        let wordEnd = min(naturalWidth, CGFloat(used) * cellWidth)
        for (i, group) in groups.enumerated() {
            // The columns from this group's cell to the next group's share its width evenly: the
            // cells of a conjunct, or a pre-base vowel sign's cell, which Core Text draws as one.
            let firstColumn = Int(group.anchorCell)
            let lastColumn = i + 1 < groups.count ? Int(groups[i + 1].anchorCell) : end
            let left = offsets[i]
            let right = i + 1 < groups.count ? offsets[i + 1] : wordEnd
            let count = lastColumn - firstColumn
            for j in 0..<count {
                edges[firstColumn + j] = origin + left + (right - left) * CGFloat(j) / CGFloat(count)
            }
        }
        if used > end - start {
            // Borrowed blank cells share whatever room is left after the word.
            let borrowed = used - (end - start)
            let blankLeft = origin + wordEnd
            let blankRight = CGFloat(start + used) * cellWidth
            for j in 0..<borrowed {
                edges[end + j] = blankLeft + (blankRight - blankLeft) * CGFloat(j) / CGFloat(borrowed)
            }
        }
        // Otherwise edges[end] stays at the cell boundary, so the spare room is the last column's.
        return true
    }

    private static func isBlank(_ c: screen_char_t) -> Bool {
        return c.complexChar == 0 && c.image == 0 && (c.code == 0 || c.code == 0x20)
    }

    // A cursor is never narrower than this fraction of the cells it covers.
    static let minimumCursorFraction: CGFloat = 0.5

    // The left and right edges of a cursor on `count` columns starting at `column`. Normally the
    // cursor covers exactly what's drawn in its columns. But a word wider than its cells takes
    // room from the blank cells after it, which is where the cursor usually is while typing, and
    // those columns can be much narrower than a cell, or have no width at all. A cursor on blank
    // columns is therefore as wide as the cells it covers, as long as that doesn't reach the next
    // column that isn't blank. Any cursor that would still be narrower than
    // `minimumCursorFraction` of its cells grows to the left over the end of what's before it, so
    // it stays visible. With a nil geometry this is the ordinary grid arithmetic.
    static func cursorEdges(column: Int32,
                            count: Int32,
                            line: UnsafePointer<screen_char_t>,
                            width: Int32,
                            geometry: ColumnGeometry?,
                            cellWidth: CGFloat) -> (left: CGFloat, right: CGFloat) {
        let end = column + count
        guard let geometry else {
            return (CGFloat(column) * cellWidth, CGFloat(end) * cellWidth)
        }
        var left = geometry.x(forColumn: column)
        var right = geometry.x(forColumn: end)
        let full = CGFloat(count) * cellWidth
        // Columns past the end of the line are blank.
        func blank(_ i: Int32) -> Bool {
            return i < 0 || i >= width || isBlank(line[Int(i)])
        }
        if right - left < full && (column..<end).allSatisfy(blank) {
            var next = end
            while next < width && blank(next) {
                next += 1
            }
            right = max(right, min(left + full, geometry.x(forColumn: next)))
        }
        let minimum = full * minimumCursorFraction
        if right - left < minimum {
            left = right - minimum
            if left < 0 {
                left = 0
                right = minimum
            }
        }
        return (left, right)
    }
}
