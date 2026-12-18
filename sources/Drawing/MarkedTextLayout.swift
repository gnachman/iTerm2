//
//  MarkedTextLayout.swift
//  iTerm2
//
//  Where an input method's marked text (text it is still composing) goes on screen. Both renderers
//  draw the rows this produces in place of the rows the marked text covers, so marked text is
//  shaped and laid out together with the text around it, exactly as it will be once committed.
//

import Foundation

@objc(iTermMarkedTextLayout)
final class MarkedTextLayout: NSObject {
    private struct Placement {
        var coord: VT100GridCoord
        var character: screen_char_t
    }

    private let gridWidth: Int32
    private let rows: [Int32: ScreenCharArray]

    // Where the input method's insertion point is, as a logical column.
    @objc let cursorCoord: VT100GridCoord
    // Where the insertion point is drawn: a visual column, at the left edge of the cell it's in
    // front of. It differs from cursorCoord only on rows with right-to-left text.
    @objc let visualCursorCoord: VT100GridCoord
    // From the first cell of marked text to just past its last cell.
    @objc let markedRange: VT100GridCoordRange
    // The first and last rows that marked text is on. firstRow > lastRow when there is none.
    @objc let firstRow: Int32
    @objc let lastRow: Int32

    // `string` is the marked text and `selectedLocation` the insertion point within it, in UTF-16
    // code units. It starts at `start`, the cursor's position, in whatever row numbering the
    // caller uses. `baseLine` gives the row with that number as it is without marked text, or nil
    // for a row that doesn't exist (which is treated as empty). It's called only during init.
    //
    // A double-width character that would be split at the end of a row moves to the next row, and
    // on a row with a double-width line attribute (DECDWL) each cell is followed by a DWL_SPACER,
    // as committed text would be.
    @objc init(string: String,
               selectedLocation: Int32,
               start: VT100GridCoord,
               gridWidth: Int32,
               ambiguousIsDoubleWidth: Bool,
               normalization: iTermUnicodeNormalization,
               unicodeVersion: Int,
               softAlternateScreen: Bool,
               baseLine: (Int32) -> ScreenCharArray?) {
        self.gridWidth = gridWidth
        let nsString = string as NSString
        var buffer = [screen_char_t](repeating: screen_char_t(), count: max(1, nsString.length * Int(kMaxParts)))
        var length: Int32 = 0
        var cursorIndex = selectedLocation
        StringToScreenChars(string,
                            &buffer,
                            screen_char_t(),
                            screen_char_t(),
                            &length,
                            ambiguousIsDoubleWidth,
                            &cursorIndex,
                            nil,
                            normalization,
                            unicodeVersion,
                            softAlternateScreen,
                            iTermDefaultJoinCrossCellSpacingMarks(),
                            nil)

        var bases = [Int32: ScreenCharArray?]()
        func base(_ row: Int32) -> ScreenCharArray? {
            if let cached = bases[row] {
                return cached
            }
            let line = baseLine(row)
            bases[row] = line
            return line
        }
        // How many cells each cell of marked text takes on a row: two on a DECDWL row.
        func stride(_ row: Int32) -> Int32 {
            guard let line = base(row) else {
                return 1
            }
            return iTermLineAttributeIsDoubleWidth(line.metadata.lineAttribute) ? 2 : 1
        }

        var placements = [Placement]()
        var coord = start
        var justWrapped = false
        var foundCursor = false
        var cursor = start
        var rangeStart: VT100GridCoord?
        var rangeEnd = start
        func wrap() {
            coord.x = 0
            coord.y += 1
            justWrapped = true
        }
        if coord.x >= gridWidth {
            wrap()
        }
        var i = Int32(0)
        while i < length {
            // A character and the DWC_RIGHT after it, if it's double width, are placed together.
            let next = i + 1 < length ? buffer[Int(i + 1)] : screen_char_t()
            let isDoubleWidth = (i + 1 < length &&
                                 (ScreenCharIsDWC_RIGHT(next) || ScreenCharIsDWL_SPACER(next)) &&
                                 next.complexChar == 0)
            let cells: Int32 = isDoubleWidth ? 2 : 1
            let rowStride = stride(coord.y)
            if coord.x > 0 && coord.x + cells * rowStride > gridWidth {
                // It doesn't fit in what's left of this row, so it goes on the next one. The cells
                // it leaves empty are blank, as they would be once it's committed.
                while coord.x < gridWidth {
                    placements.append(Placement(coord: coord, character: Self.blank))
                    coord.x += 1
                }
                wrap()
                continue
            }
            // Here it fits, or the row is too narrow for it even when empty. Then as much of it
            // as fits is placed, so a one-column row can't keep wrapping forever.
            if cursorIndex >= i && cursorIndex < i + cells {
                foundCursor = true
                cursor = coord
            }
            if rangeStart == nil {
                rangeStart = coord
            }
            for k in 0..<cells {
                let c = Self.styled(buffer[Int(i + k)])
                if coord.x < gridWidth {
                    placements.append(Placement(coord: coord, character: c))
                }
                if rowStride == 2 && coord.x + 1 < gridWidth {
                    var spacer = c
                    ScreenCharSetDWL_SPACER(&spacer)
                    placements.append(Placement(coord: VT100GridCoordMake(coord.x + 1, coord.y),
                                                character: spacer))
                }
                coord.x += rowStride
            }
            justWrapped = false
            if coord.x >= gridWidth {
                wrap()
            }
            rangeEnd = coord
            i += cells
        }
        if !foundCursor {
            cursor = justWrapped ? VT100GridCoordMake(gridWidth, coord.y - 1) : coord
        }
        cursorCoord = cursor
        markedRange = VT100GridCoordRangeMake(rangeStart?.x ?? start.x,
                                              rangeStart?.y ?? start.y,
                                              rangeEnd.x,
                                              rangeEnd.y)
        firstRow = placements.first?.coord.y ?? 0
        lastRow = placements.last?.coord.y ?? -1

        var rows = [Int32: ScreenCharArray]()
        if firstRow <= lastRow {
            for row in firstRow...lastRow {
                rows[row] = Self.line(base(row),
                                      width: gridWidth,
                                      placements: placements.filter { $0.coord.y == row })
            }
        }
        self.rows = rows
        visualCursorCoord = VT100GridCoordMake(Self.visualColumn(forInsertionPoint: cursor.x,
                                                                 bidiInfo: rows[cursor.y]?.bidiInfo,
                                                                 width: gridWidth),
                                               cursor.y)
    }

    // The row numbered `row` with the marked text on it, at least as wide as the grid, or nil if
    // marked text isn't on that row.
    @objc(lineOnRow:)
    func line(onRow row: Int32) -> ScreenCharArray? {
        return rows[row]
    }

    // Marked text has the default colors and a single underline.
    private static func styled(_ input: screen_char_t) -> screen_char_t {
        var c = input
        c.foregroundColor = UInt32(ALTSEM_DEFAULT)
        c.fgGreen = 0
        c.fgBlue = 0
        c.foregroundColorMode = ColorModeAlternate.rawValue

        c.backgroundColor = UInt32(ALTSEM_DEFAULT)
        c.bgGreen = 0
        c.bgBlue = 0
        c.backgroundColorMode = ColorModeAlternate.rawValue

        c.underline = 1
        ScreenCharSetUnderlineStyle(&c, .single)
        c.strikethrough = 0
        c.rtlStatus = .unknown
        return c
    }

    // An empty cell with the default colors, for a cell marked text skips at the end of a row.
    private static var blank: screen_char_t {
        var c = styled(screen_char_t())
        c.underline = 0
        return c
    }

    private static func line(_ base: ScreenCharArray?,
                             width: Int32,
                             placements: [Placement]) -> ScreenCharArray {
        let original = base ?? ScreenCharArray.emptyLine(ofLength: width)
        let padded = original.length >= width ? original : original.paddedOrTruncated(toLength: UInt(width))
        guard let result = padded.mutableCopy() as? MutableScreenCharArray else {
            it_fatalError("mutableCopy of ScreenCharArray isn't mutable")
        }
        let cells = result.mutableLine
        let length = result.length
        let written = placements.filter { $0.coord.x >= 0 && $0.coord.x < length }
        var cleared = written.map { $0.coord.x }
        if let first = cleared.min(), let last = cleared.max() {
            // Look for a double-width character the marked text covers only half of before
            // writing, since its right half is about to be overwritten.
            let orphanedLeft = withExtendedLifetime(padded) {
                orphanedLeftHalf(before: first, in: padded.line, length: length)
            }
            for placement in written {
                cells[Int(placement.coord.x)] = placement.character
            }
            // Blank the half that's left, as committing the text would.
            var orphans = [Int32]()
            if let x = orphanedLeft {
                orphans.append(x)
            }
            var right = last + 1
            while right < length && ScreenCharIsDWL_SPACER(cells[Int(right)]) {
                right += 1
            }
            if right < length && ScreenCharIsDWC_RIGHT(cells[Int(right)]) {
                orphans.append(right)
            }
            for x in orphans {
                cells[Int(x)].code = 0
                cells[Int(x)].complexChar = 0
                cells[Int(x)].image = 0
                cells[Int(x)].virtualPlaceholder = 0
            }
            cleared += orphans
        }
        clearExternalAttributes(of: cleared, in: result)

        // The row's bidi info describes it without the marked text, so work it out again. Rows
        // without any don't get it: either bidi is off or they're left to right, and marked text
        // was never reordered there.
        if original.bidiInfo != nil {
            let bidiInfo = BidiDisplayInfoObjc(result, paddedTo: width)
            result.bidiInfo = bidiInfo
            BidiDisplayInfoObjc.annotate(bidiInfo: bidiInfo, msca: result)
        }
        return result
    }

    // The column of a double-width character just before `first` whose right half is at or after
    // `first`, skipping the DWL_SPACERs of a DECDWL row. Nil if there isn't one.
    private static func orphanedLeftHalf(before first: Int32,
                                         in line: UnsafePointer<screen_char_t>,
                                         length: Int32) -> Int32? {
        var left = first - 1
        while left >= 0 && ScreenCharIsDWL_SPACER(line[Int(left)]) {
            left -= 1
        }
        guard left >= 0 else {
            return nil
        }
        var rightHalf = left + 1
        while rightHalf < length && ScreenCharIsDWL_SPACER(line[Int(rightHalf)]) {
            rightHalf += 1
        }
        guard rightHalf < length && ScreenCharIsDWC_RIGHT(line[Int(rightHalf)]) else {
            return nil
        }
        return left
    }

    // The underline color, link, and so on of the cells under the marked text don't belong to it.
    // A cell's line attribute and block stay, since they describe the row.
    private static func clearExternalAttributes(of columns: [Int32], in line: MutableScreenCharArray) {
        guard !columns.isEmpty, let original = line.eaIndex else {
            return
        }
        let index = original.mutableCopy(withLength: line.length)
        let lineAttribute = line.metadata.lineAttribute
        for x in columns {
            let old = index.attribute(at: x)
            let kept = iTermExternalAttribute(havingUnderlineColor: false,
                                              underlineColor: VT100TerminalColorValue(),
                                              url: nil,
                                              blockIDList: old?.blockIDList,
                                              controlCode: nil,
                                              dualModeForeground: iTermDualModeColor(),
                                              dualModeBackground: iTermDualModeColor())
            index.setAttributes(kept?.copy(with: lineAttribute) ?? iTermExternalAttribute(lineAttribute: lineAttribute),
                                at: x,
                                count: 1)
        }
        line.setExternalAttributesIndex(index)
    }

    // The visual column at whose left edge an insertion point at logical column `x` is drawn. It
    // goes next to the character before it, as that's what was just typed: on its right if it's
    // left to right and on its left if it's right to left. At the start of the row it goes next
    // to the first character instead.
    @objc(visualColumnForInsertionPoint:bidiInfo:width:)
    static func visualColumn(forInsertionPoint x: Int32,
                             bidiInfo: BidiDisplayInfoObjc?,
                             width: Int32) -> Int32 {
        guard let bidiInfo, x >= 0, bidiInfo.numberOfCells > 0 else {
            return x
        }
        let lut = bidiInfo.lut
        let rtl = bidiInfo.rtlIndexes
        let result: Int32
        if x == 0 {
            result = rtl.contains(0) ? lut[0] + 1 : lut[0]
        } else {
            let previous = Int(min(x - 1, bidiInfo.numberOfCells - 1))
            result = rtl.contains(previous) ? lut[previous] : lut[previous] + 1
        }
        return max(0, min(width, result))
    }
}
