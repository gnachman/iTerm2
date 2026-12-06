//
//  HDRTextUnderFadingCursor.swift
//  iTerm2
//
//  HDR text for the character on a filled block cursor that fades with Smooth Blink. The
//  character on an opaque cursor is never HDR text, and the same character without a cursor is,
//  so while the cursor fades the boost has to come back gradually. Whether the character may be
//  boosted at all is decided against its cell's own background, by the rule that applies to text
//  without a cursor, so the decision does not change during the fade and does not depend on the
//  cursor's color. Both renderers take the gain from here, so the character brightens the same
//  way in each.
//

import Foundation

@objc(iTermHDRTextUnderFadingCursor)
final class HDRTextUnderFadingCursor: NSObject {
    // The gain for the character on a block cursor drawn at `fadeAlpha`, given `textGain`, the
    // gain HDR text has elsewhere in the pane (1 for no boost). The gain is 1 at alpha 1, where
    // the character is drawn as on a cursor that does not fade, and grows linearly to the full
    // text gain as the alpha falls to 0, where the cursor is no longer drawn and the character
    // is ordinary text. Neither end of the fade jumps.
    @objc(gainForTextGain:fadeAlpha:)
    static func gain(textGain: CGFloat, fadeAlpha: CGFloat) -> CGFloat {
        guard textGain > 1 else {
            return 1
        }
        let alpha = max(0, min(1, fadeAlpha))
        return 1 + (textGain - 1) * (1 - alpha)
    }

    // Whether HDR text may brighten text over a background with these red, green and blue: when
    // the background's perceived brightness is below one half. This is the rule for text in
    // every cell. Anything after the first three components is ignored.
    static func isEligible(background: [CGFloat]) -> Bool {
        return PerceivedBrightness(background[0], background[1], background[2]) < 0.5
    }

    // The gain for the character on a block cursor fading at `fadeAlpha` in a cell whose own
    // background, without the cursor, is `cellBackground` (red, green and blue): 1 when text over
    // that background is not HDR text, otherwise gain(textGain:fadeAlpha:). The caller passes
    // the components in the color space its own text pass tests, so the character on the cursor
    // is decided as the same character without a cursor is: generic RGB in the legacy renderer,
    // and the configured color space of the per-frame colors in the GPU renderer.
    static func gain(textGain: CGFloat, fadeAlpha: CGFloat, cellBackground: [CGFloat]) -> CGFloat {
        guard isEligible(background: cellBackground) else {
            return 1
        }
        return gain(textGain: textGain, fadeAlpha: fadeAlpha)
    }

    // The same for callers in Objective-C: `cellBackground` points at red, green and blue.
    @objc(gainForTextGain:fadeAlpha:cellBackground:)
    static func gain(textGain: CGFloat, fadeAlpha: CGFloat, cellBackground: UnsafePointer<CGFloat>) -> CGFloat {
        return gain(textGain: textGain,
                    fadeAlpha: fadeAlpha,
                    cellBackground: Array(UnsafeBufferPointer(start: cellBackground, count: 3)))
    }
}
