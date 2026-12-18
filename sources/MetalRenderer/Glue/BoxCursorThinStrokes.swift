//
//  BoxCursorThinStrokes.swift
//  iTerm2
//
//  Thin strokes for the GPU renderer's glyphs, including those under a filled block cursor,
//  whose colors the cursor changes after the row's glyphs were chosen, and the color comparison
//  that both the GPU and the legacy renderer use for the thin strokes settings that depend on the
//  background.
//

import Foundation
import simd

@objc(iTermBoxCursorThinStrokes)
final class BoxCursorThinStrokes: NSObject {
    // Whether `background` counts as darker than `foreground` for the thin strokes settings for
    // dark backgrounds: its perceived brightness, 0.30 R + 0.59 G + 0.11 B, is lower than the
    // text's. Both renderers decide with this function so that the same colors get the same
    // strokes in each. Alpha is ignored.
    @objc(backgroundIsDarker:thanForeground:)
    static func backgroundIsDarker(_ background: vector_float4,
                                   than foreground: vector_float4) -> Bool {
        return SIMDPerceivedBrightness(background) < SIMDPerceivedBrightness(foreground)
    }

    // Whether a glyph in `foreground` over `background` is drawn with thin strokes under the
    // profile's setting. The settings for dark backgrounds use thin strokes when the background
    // is darker than the text.
    @objc(useThinStrokesWithSetting:isRetina:background:foreground:)
    static func useThinStrokes(setting: iTermThinStrokesSetting,
                               isRetina: Bool,
                               background: vector_float4,
                               foreground: vector_float4) -> Bool {
        switch setting {
        case .always:
            return true
        case .never:
            return false
        case .retinaOnly:
            return isRetina
        case .retinaDarkBackgroundsOnly:
            if !isRetina {
                return false
            }
        case .darkBackgroundsOnly:
            break
        @unknown default:
            break
        }
        return backgroundIsDarker(background, than: foreground)
    }

    // Gives each of the `count` glyph keys in `keys` that is drawn in a column the cursor covers
    // the thin strokes decision for that column's colors under the cursor. `columns` and
    // `coverages` list the `columnCount` columns the box covers and the fraction of each, as
    // -[iTermMetalCursorInfo enumerateBoxCoverageInRowOfWidth:block:] gives them. The text color
    // of a covered column in `attributes` is already crossfaded toward the cursor's text color.
    // Its background is crossfaded here toward `cursorColor` by its coverage times `fade`, as the
    // driver crossfades it, starting from `cursorCellBackground` in the cursor's own column
    // `cursorColumn` and from the column's background in `attributes` elsewhere.
    @objc(applyToGlyphKeys:count:columns:coverages:columnCount:fade:cursorColor:cursorColumn:cursorCellBackground:attributes:setting:isRetina:)
    static func apply(to keys: UnsafeMutablePointer<iTermMetalGlyphKey>,
                      count: Int,
                      columns: UnsafePointer<Int32>,
                      coverages: UnsafePointer<Float>,
                      columnCount: Int,
                      fade: Float,
                      cursorColor: vector_float4,
                      cursorColumn: Int32,
                      cursorCellBackground: vector_float4,
                      attributes: UnsafePointer<iTermMetalGlyphAttributes>,
                      setting: iTermThinStrokesSetting,
                      isRetina: Bool) {
        switch setting {
        case .always, .never, .retinaOnly:
            // These settings do not depend on the colors, so the row's decision stands.
            return
        default:
            break
        }
        guard columnCount > 0 else {
            return
        }
        // The thin strokes decision for each covered column, in the order of `columns`, in a
        // buffer on the stack because this runs every frame.
        withUnsafeTemporaryAllocation(of: Bool.self, capacity: columnCount) { decisions in
            for i in 0..<columnCount {
                let column = columns[i]
                let t = coverages[i] * fade
                let cell = attributes[Int(column)]
                let normalBackground = column == cursorColumn ? cursorCellBackground : cell.backgroundColor
                let background = simd_mix(normalBackground, cursorColor, simd_make_float4(t, t, t, t))
                decisions[i] = useThinStrokes(setting: setting,
                                              isRetina: isRetina,
                                              background: background,
                                              foreground: cell.foregroundColor)
            }
            for i in 0..<count {
                let column = keys[i].visualColumn
                for j in 0..<columnCount where columns[j] == column {
                    keys[i].thinStrokes = ObjCBool(decisions[j])
                }
            }
        }
    }
}
