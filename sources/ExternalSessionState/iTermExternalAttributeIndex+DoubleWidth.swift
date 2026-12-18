//
//  iTermExternalAttributeIndex+DoubleWidth.swift
//  iTerm2
//
//  Keeps a line's external attributes in step with its cells when DWL_SPACERs
//  are added or removed for double-width (DECDWL/DECDHL) lines.
//

import Foundation

@objc
extension iTermExternalAttributeIndex {
    /// Returns attributes for a double-width line's cells after compacting them with
    /// ScreenCharCompactRemovingDWLSpacers: the attribute of the cell at 2x moves to x.
    /// `physicalLength` is the number of cells before compacting, spacers included.
    @objc(compactedFromDoubleWidth:physicalLength:)
    static func compacted(fromDoubleWidth source: iTermExternalAttributeIndexReading?,
                          physicalLength: Int32) -> iTermExternalAttributeIndex? {
        guard let source else {
            return nil
        }
        let result = iTermExternalAttributeIndex()
        for x in 0..<(physicalLength / 2) {
            if let ea = source.attribute(at: x * 2) {
                result.setAttributes(ea, at: x, count: 1)
            }
        }
        return result
    }

    /// Call after the cells of a `width`-cell line were expanded in place with
    /// ScreenCharExpandWithDWLSpacers, so the character that was at x is now at 2x, followed by
    /// its DWL_SPACER at 2x+1. The first `contentLength` cells held content. The spacer gets its
    /// character's attribute, as it gets its SGR bits. Cells at and past `2 * contentLength` were
    /// cleared to the fill character and get `fill`.
    @objc(expandForDoubleWidthWithContentLength:width:fill:)
    func expandForDoubleWidth(contentLength: Int32,
                              width: Int32,
                              fill: iTermExternalAttribute?) {
        let old = (0..<contentLength).map { attribute(at: $0) }
        erase(in: VT100GridRangeMake(0, width))
        for (x, ea) in old.enumerated() {
            if let ea {
                setAttributes(ea, at: Int32(x) * 2, count: 2)
            }
        }
        setFill(fill, from: contentLength * 2, width: width)
    }

    /// Call after the cells of a `width`-cell double-width line were compacted in place with
    /// ScreenCharCompactRemovingDWLSpacers, so the character that was at 2x is now at x. Cells at
    /// and past `width / 2` were cleared to the fill character and get `fill`.
    @objc(compactFromDoubleWidthWithWidth:fill:)
    func compactFromDoubleWidth(width: Int32,
                                fill: iTermExternalAttribute?) {
        let effectiveWidth = width / 2
        let old = (0..<effectiveWidth).map { attribute(at: $0 * 2) }
        erase(in: VT100GridRangeMake(0, width))
        for (x, ea) in old.enumerated() {
            if let ea {
                setAttributes(ea, at: Int32(x), count: 1)
            }
        }
        setFill(fill, from: effectiveWidth, width: width)
    }

    private func setFill(_ fill: iTermExternalAttribute?, from start: Int32, width: Int32) {
        guard let fill, start < width else {
            return
        }
        setAttributes(fill, at: start, count: width - start)
    }
}
