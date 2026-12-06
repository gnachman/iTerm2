//
//  CoreTextLineRenderingHelper.swift
//  iTerm2
//
//  Created by George Nachman on 11/22/24.
//

@objc
extension iTermCoreTextLineRenderingHelper {
    // If `anchorCharacters` is non-nil, it receives, for each glyph, the character whose display
    // cell that glyph's position is measured from when `alignToZero` is set: its group's anchor,
    // the group's lowest character index. Usually that is in the glyph's own cell, but a pre-base
    // vowel sign that joins the preceding group (the ि in “त्रि”) or a vowel sign after a conjunct
    // (the ा in “क्या”) is measured from its group's cell.
    @objc(alignGlyphsToGridWithGlyphIndex:length:xOriginsForCharacters:alignToZero:positions:advances:lastMaxExtent:characterIndexToDisplayCell:anchorCharacters:)
    func alignGlyphsToGrid(glyphIndex glyphIndexToCharacterIndex: UnsafePointer<CFIndex>,
                           length glyphCount: Int32,
                           xOriginsForCharacters: UnsafePointer<CGFloat>,
                           alignToZero: Bool,
                           positions: UnsafeMutablePointer<CGPoint>,
                           advances: UnsafePointer<CGSize>,
                           lastMaxExtent: UnsafeMutablePointer<CGFloat>,
                           characterIndexToDisplayCell: UnsafePointer<Int32>,
                           anchorCharacters: UnsafeMutablePointer<CFIndex>?) {

        let count = Int(glyphCount)

        // Maps glyph index to glyph index sorted by left-to-right position.
        let permutation = (0..<count).sorted { lhs, rhs in
            let ld = characterIndexToDisplayCell[Int(glyphIndexToCharacterIndex[lhs])]
            let rd = characterIndexToDisplayCell[Int(glyphIndexToCharacterIndex[rhs])]
            if ld != rd {
                return ld < rd
            }

            // Within a display column, order by DECREASING advance so the BASE glyph
            // (nonzero advance) comes before its zero-advance combining marks. The
            // previous tie-break sorted by TRAILING edge (position.x + advance),
            // which for a zero-advance mark is just its own x and so sorted the mark
            // ahead of the base; columnBaseline was then taken from the mark, shifting
            // the base glyph when Core Text gave the mark a nonzero x offset (Arabic
            // base + haraka) and diverging from Metal, which anchors the cluster by
            // cell. Base-first keeps the existing comment (base before its marks) true.
            if advances[lhs].width != advances[rhs].width {
                return advances[lhs].width > advances[rhs].width
            }

            return lhs < rhs
        }

        var lastDisplayColumn = Int32(-1)
        var maxExtent = lastMaxExtent.pointee

        // Baseline for the current group: the run-space x of its leftmost glyph
        // that has an advance. Anchoring to the group's own glyphs, rather than
        // to the previous glyph's trailing edge, is what makes a run whose
        // display order runs opposite to its glyph order lay out correctly.
        // That happens for an LTR island embedded in an RTL line, e.g. a "8)"
        // or "10)" list marker: its digits and paren are a single left-to-right
        // run, but the surrounding RTL line places that run's columns
        // right-to-left, so the glyphs must be un-piled column by column. The
        // permutation visits columns left-to-right and, within a column, the
        // base glyph before its combining marks, so each glyph keeps its offset
        // from the base and combining marks still land on their base.
        // Zero-advance glyphs (combining marks) never move the baseline, so a
        // mark that Core Text offsets to the left of its base cannot shift it.
        //
        // The leftmost spacing glyph, not the base, sets the baseline so a
        // pre-base vowel sign (ि in “दि”, which Core Text draws before its
        // consonant) starts at the cluster's first cell instead of hanging into
        // the cell before it.
        //
        // Columns are gathered into groups first. The caller's display cells
        // already put a vowel sign that follows a conjunct in the conjunct's
        // cell (see -adjustedDisplayCells), so it joins the conjunct's group.
        // Each group is anchored at its lowest character index, which is always
        // a character in its first column. A pre-base vowel sign (like Devanagari ि in “त्रि”) is
        // stored after its consonant, so it gets a later column, but CoreText
        // draws it to the left of that consonant. It joins the preceding group,
        // which then starts at the vowel sign's x, so the cluster keeps
        // CoreText's internal layout instead of the sign being pushed past the
        // consonant. The test requires a later character than any in the group,
        // which a reversed LTR island (whose later columns hold earlier
        // characters) never satisfies.
        struct Group {
            var baseline: CGFloat
            var hasSpacingGlyph: Bool
            var anchorCharacter: CFIndex
            var maxCharacter: CFIndex

            mutating func add(position: CGFloat, advance: CGFloat, character: CFIndex) {
                maxCharacter = max(maxCharacter, character)
                anchorCharacter = min(anchorCharacter, character)
                guard advance > 0 else {
                    return
                }
                if !hasSpacingGlyph || position < baseline {
                    baseline = position
                }
                hasSpacingGlyph = true
            }
        }
        var groups = [Group]()
        var groupForGlyph = [Int](repeating: 0, count: count)

        for i in 0..<count {
            let j = permutation[i]
            let c = glyphIndexToCharacterIndex[j]
            let displayColumn = characterIndexToDisplayCell[c]
            let savedPosition = positions[j].x
            let advance = advances[j].width
            if displayColumn != lastDisplayColumn {
                if let group = groups.last,
                   savedPosition < group.baseline,
                   c > group.maxCharacter {
                    groups[groups.count - 1].add(position: savedPosition, advance: advance, character: c)
                } else {
                    groups.append(Group(baseline: savedPosition,
                                        hasSpacingGlyph: advance > 0,
                                        anchorCharacter: c,
                                        maxCharacter: c))
                }
            } else {
                groups[groups.count - 1].add(position: savedPosition, advance: advance, character: c)
            }
            groupForGlyph[j] = groups.count - 1
            lastDisplayColumn = displayColumn
            maxExtent = max(maxExtent, savedPosition + advance)
        }

        for i in 0..<count {
            let j = permutation[i]
            let group = groups[groupForGlyph[j]]
            let savedPosition = positions[j].x
            anchorCharacters?[j] = group.anchorCharacter
            if alignToZero {
                positions[j].x = savedPosition - group.baseline
            } else {
                // Characters drawn in the same cell share an origin, so measuring
                // every glyph from the anchor's origin keeps a base and its marks
                // where they were, and puts a glyph from another column (a pre-base
                // sign, or a vowel sign after a conjunct) in its group's cell.
                positions[j].x = xOriginsForCharacters[group.anchorCharacter] + (savedPosition - group.baseline)
            }
        }
        lastMaxExtent.pointee = maxExtent
    }
}
