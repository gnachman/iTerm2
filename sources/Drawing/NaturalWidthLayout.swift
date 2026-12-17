//
//  NaturalWidthLayout.swift
//  iTerm2
//
//  Lays out a row's complex-script words at their natural width.
//
//  A Devanagari glyph can be anywhere from two thirds of a cell to more than one and a half cells
//  wide, so drawing each cluster at the start of its own cell leaves gaps in a word's headline and
//  makes narrow letters collide. Instead each complex-script word is drawn as Core Text lays it
//  out. The result is a ColumnGeometry for the row that gives each column the x position where its
//  glyphs are drawn, which both renderers share.
//
//  Words are placed a run at a time. A run is a sequence of words separated only by blank cells.
//  It starts after the last other character before its first word, or at the start of the row,
//  and it ends at the first other character after its last word, or at the end of the row. Each
//  word starts at its own cell, or further right if that's what it takes to leave a gap after the
//  word before it. If the run then reaches past its end, words move left, as little as possible,
//  into the blank cells before them. The run stays between the cell boundaries where the
//  characters around it are, so every column outside the runs stays exactly at its cell: an ASCII
//  table drawn with | and - keeps its dividers in place.
//
//  As a last resort, a run that ends at the end of the row and doesn't fit tightens the spacing of
//  its last word's letters a little, so the word ends at the edge instead of being cut off there.
//
//  A run that doesn't fit falls back to placing each of its words at its own cell. There a word
//  narrower than its cells leaves the spare room after its last letter, and a wider one may take
//  room from blank cells after it. A word that can't be laid out either way (it overflows into
//  text, or its glyphs aren't in order) is left as before.
//

import Foundation

@objc(iTermNaturalWidthLayout)
final class NaturalWidthLayout: NSObject {
    // Within this distance, a word fits its cells.
    private static let tolerance: CGFloat = 0.01

    // The gap left between two words of a run, as a fraction of a cell. A run that has room uses
    // the preferred gap; one that doesn't uses the largest gap that fits, down to the minimum.
    private static let preferredWordGap: CGFloat = 0.5
    private static let minimumWordGap: CGFloat = 0.25

    // How much the last word of a run at the end of the row may tighten its letter spacing to fit:
    // its glyph groups move toward its start by up to this fraction of their distance from it.
    private static let maximumTightening: CGFloat = 0.2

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
        for run in runs(of: words, line: line, width: Int(width)) {
            if layOut(run: run,
                      line: line,
                      width: Int(width),
                      cellWidth: cellWidth,
                      groupsByCell: groupsByCell,
                      edges: &edges) {
                changed = true
                continue
            }
            for word in run.words {
                if layOut(word: word,
                          line: line,
                          width: Int(width),
                          cellWidth: cellWidth,
                          groupsByCell: groupsByCell,
                          edges: &edges) {
                    changed = true
                }
            }
        }
        guard changed else {
            return nil
        }
        return ColumnGeometry(edges: edges, cellWidth: cellWidth)
    }

    // Words separated only by blank cells. `start` is the column after the last character before
    // the first word that isn't blank, or 0 if there is none. `limit` is the column of the first
    // character after the last word that isn't blank, or the row's width if there is none.
    private struct Run {
        var words: [NSRange]
        var start: Int
        var limit: Int
    }

    private static func runs(of words: [NSRange], line: UnsafePointer<screen_char_t>, width: Int) -> [Run] {
        var result = [Run]()
        var current = [NSRange]()
        var start = 0
        for (i, word) in words.enumerated() {
            if current.isEmpty {
                start = word.location
                while start > 0 && isBlank(line[start - 1]) {
                    start -= 1
                }
            }
            current.append(word)
            var next = NSMaxRange(word)
            while next < width && isBlank(line[next]) {
                next += 1
            }
            if i + 1 < words.count && words[i + 1].location == next && next > NSMaxRange(word) {
                continue
            }
            result.append(Run(words: current, start: start, limit: next))
            current = []
        }
        return result
    }

    // A word's glyph groups, each one's x relative to the word's start, and its natural width.
    private struct Measurement {
        var groups: [CoreTextGlyphGroup]
        var offsets: [CGFloat]
        // How far each group's glyphs reach, relative to the word's start, at natural spacing.
        var extents: [CGFloat]
        var naturalWidth: CGFloat
    }

    private static func measure(word: NSRange,
                                groupsByCell: [Int32: (string: Int, group: CoreTextGlyphGroup)]) -> Measurement? {
        let start = word.location
        let end = NSMaxRange(word)
        let entries = (start..<end).compactMap { groupsByCell[Int32($0)] }
        guard let first = entries.first,
              first.group.anchorCell == start,
              entries.allSatisfy({ $0.string == first.string }) else {
            DLog("Word \(word) has no glyph group at its first cell or spans strings")
            return nil
        }
        let groups = entries.map { $0.group }
        let offsets = groups.map { $0.baseline - first.group.baseline }
        let naturalWidth = (groups.map { $0.maxExtent }.max() ?? 0) - first.group.baseline
        for i in 1..<max(1, offsets.count) where offsets[i] <= offsets[i - 1] {
            DLog("Word \(word) has glyph groups out of order: \(offsets)")
            return nil
        }
        guard naturalWidth > 0 else {
            return nil
        }
        return Measurement(groups: groups,
                           offsets: offsets,
                           extents: groups.map { $0.maxExtent - first.group.baseline },
                           naturalWidth: naturalWidth)
    }

    // The measurement with its letter spacing tightened by `amount`: each glyph group moves
    // toward the word's start by that fraction of its offset. Its glyphs keep their size.
    private static func tightened(_ m: Measurement, by amount: CGFloat) -> Measurement {
        let offsets = m.offsets.map { $0 * (1 - amount) }
        let width = zip(m.extents, m.offsets).map { extent, offset in extent - offset * amount }.max() ?? 0
        return Measurement(groups: m.groups, offsets: offsets, extents: m.extents, naturalWidth: width)
    }

    // Sets the edges of a word's own columns for a word drawn from `origin` whose last glyph
    // group ends at `origin + wordEnd`.
    private static func place(word: NSRange,
                              measurement m: Measurement,
                              origin: CGFloat,
                              wordEnd: CGFloat,
                              edges: inout [CGFloat]) {
        let end = NSMaxRange(word)
        for (i, group) in m.groups.enumerated() {
            // The columns from this group's cell to the next group's share its width evenly: the
            // cells of a conjunct, or a pre-base vowel sign's cell, which Core Text draws as one.
            let firstColumn = Int(group.anchorCell)
            let lastColumn = i + 1 < m.groups.count ? Int(m.groups[i + 1].anchorCell) : end
            let left = m.offsets[i]
            let right = i + 1 < m.groups.count ? m.offsets[i + 1] : wordEnd
            let count = lastColumn - firstColumn
            for j in 0..<count {
                edges[firstColumn + j] = origin + left + (right - left) * CGFloat(j) / CGFloat(count)
            }
        }
    }

    // Spreads the columns in `columns` evenly from `left` to `right`.
    private static func spread(_ columns: Range<Int>, from left: CGFloat, to right: CGFloat, edges: inout [CGFloat]) {
        let count = columns.count
        for (j, column) in columns.enumerated() {
            edges[column] = left + (right - left) * CGFloat(j) / CGFloat(count)
        }
    }

    // Lays out a run, shifting words right where needed to keep a gap between them and then left
    // where needed to end in time. Returns false, leaving the edges alone, if a word can't be
    // measured or the run doesn't fit between its start and its limit.
    private static func layOut(run: Run,
                               line: UnsafePointer<screen_char_t>,
                               width: Int,
                               cellWidth: CGFloat,
                               groupsByCell: [Int32: (string: Int, group: CoreTextGlyphGroup)],
                               edges: inout [CGFloat]) -> Bool {
        var measurements = [Measurement]()
        for word in run.words {
            guard let m = measure(word: word, groupsByCell: groupsByCell) else {
                return false
            }
            measurements.append(m)
        }
        let firstWord = run.words[0]
        let lastWord = run.words[run.words.count - 1]
        let startX = CGFloat(run.start) * cellWidth
        let limitX = CGFloat(run.limit) * cellWidth
        // Blank cells between the run and a character next to it keep a gap there too. The ends of
        // the row need none.
        let gapBefore = run.start > 0 && firstWord.location > run.start
        let gapAfter = run.limit < width && run.limit > NSMaxRange(lastWord)

        // Where each word starts with `gap` between words, or nil if the run doesn't fit.
        func layOutWords(gap: CGFloat, measurements: [Measurement]) -> [CGFloat]? {
            // Rightward: each word at its own cell unless that's too close to the word before.
            var origins = [CGFloat]()
            var previousEnd = -CGFloat.infinity
            for (word, m) in zip(run.words, measurements) {
                let origin = max(CGFloat(word.location) * cellWidth, previousEnd + gap)
                origins.append(origin)
                previousEnd = origin + m.naturalWidth
            }
            // Leftward: each word no further right than leaves room for what follows it.
            var nextStart = limitX - (gapAfter ? gap : 0) + gap
            for i in origins.indices.reversed() {
                origins[i] = min(origins[i], nextStart - gap - measurements[i].naturalWidth)
                nextStart = origins[i]
            }
            let lowest = startX + (gapBefore ? gap : 0)
            guard origins[0] >= lowest - tolerance else {
                return nil
            }
            // Within the tolerance, a run that just fits can reach a hair past its start. Keep it
            // inside, since edges before the run stay where they are.
            origins[0] = max(origins[0], lowest)
            return origins
        }

        // How much room a run needs only grows with the gap, so search for the largest that fits.
        var placed = measurements
        var origins: [CGFloat]
        if let preferred = layOutWords(gap: preferredWordGap * cellWidth, measurements: measurements) {
            origins = preferred
        } else if let minimum = layOutWords(gap: minimumWordGap * cellWidth, measurements: measurements) {
            origins = minimum
            var low = minimumWordGap * cellWidth
            var high = preferredWordGap * cellWidth
            for _ in 0..<8 {
                let middle = (low + high) / 2
                if let candidate = layOutWords(gap: middle, measurements: measurements) {
                    low = middle
                    origins = candidate
                } else {
                    high = middle
                }
            }
        } else if run.limit == width,
                  let (tightenedOrigins, tightenedMeasurements) = tightenLastWord(
                    measurements: measurements,
                    layOut: { layOutWords(gap: minimumWordGap * cellWidth, measurements: $0) }) {
            // The run ends at the edge of the row, where the alternative is cutting off a letter.
            origins = tightenedOrigins
            placed = tightenedMeasurements
        } else {
            DLog("Run of \(run.words) from \(run.start) to \(run.limit) doesn't fit")
            return false
        }

        // Blank columns before the first word share the room up to where it starts.
        if firstWord.location > run.start {
            spread(run.start..<firstWord.location, from: startX, to: origins[0], edges: &edges)
        }
        for (i, word) in run.words.enumerated() {
            let m = placed[i]
            let origin = origins[i]
            let end = NSMaxRange(word)
            place(word: word, measurement: m, origin: origin, wordEnd: m.naturalWidth, edges: &edges)
            // The word's last column keeps any spare room up to its cell boundary, as long as
            // that doesn't reach into where the next word starts.
            let nextStart = i + 1 < run.words.count ? origins[i + 1] : limitX
            let nextColumn = i + 1 < run.words.count ? run.words[i + 1].location : run.limit
            let right = min(max(origin + m.naturalWidth, CGFloat(end) * cellWidth), nextStart)
            if nextColumn > end {
                spread(end..<nextColumn, from: right, to: nextStart, edges: &edges)
            }
        }
        return true
    }

    // Tightens the last word's letter spacing as little as lets `layOut` fit the run, up to
    // maximumTightening. Returns the origins and the measurements with the last one tightened, or
    // nil if even the most tightening doesn't fit.
    private static func tightenLastWord(
        measurements: [Measurement],
        layOut: ([Measurement]) -> [CGFloat]?) -> ([CGFloat], [Measurement])? {
        let last = measurements.count - 1
        func attempt(_ amount: CGFloat) -> ([CGFloat], [Measurement])? {
            var candidate = measurements
            candidate[last] = tightened(measurements[last], by: amount)
            guard let origins = layOut(candidate) else {
                return nil
            }
            return (origins, candidate)
        }
        guard var best = attempt(maximumTightening) else {
            return nil
        }
        var low: CGFloat = 0
        var high = maximumTightening
        for _ in 0..<8 {
            let middle = (low + high) / 2
            if let candidate = attempt(middle) {
                high = middle
                best = candidate
            } else {
                low = middle
            }
        }
        return best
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
        guard let m = measure(word: word, groupsByCell: groupsByCell) else {
            return false
        }

        // A word wider than its cells takes blank cells after it.
        var used = end - start
        while m.naturalWidth > CGFloat(used) * cellWidth + tolerance &&
                start + used < width &&
                isBlank(line[start + used]) {
            used += 1
        }
        guard m.naturalWidth <= CGFloat(used) * cellWidth + tolerance else {
            DLog("Word \(word) is \(m.naturalWidth) wide and has no room for it")
            return false
        }

        let origin = CGFloat(start) * cellWidth
        let wordEnd = min(m.naturalWidth, CGFloat(used) * cellWidth)
        place(word: word, measurement: m, origin: origin, wordEnd: wordEnd, edges: &edges)
        if used > end - start {
            // Borrowed blank cells share whatever room is left after the word.
            spread(end..<(start + used), from: origin + wordEnd, to: CGFloat(start + used) * cellWidth, edges: &edges)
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
