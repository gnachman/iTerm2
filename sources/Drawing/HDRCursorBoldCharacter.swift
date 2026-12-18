//
//  HDRCursorBoldCharacter.swift
//  iTerm2
//
//  Whether the character on an HDR block cursor is drawn bold. Both renderers ask here with the
//  same inputs, so the character changes weight on the same frame in each.
//

import Foundation

@objc(iTermHDRCursorBoldCharacter)
final class HDRCursorBoldCharacter: NSObject {
    // Whether the character on a filled HDR cursor is drawn bold, given `componentValue`, the
    // cursor's HDR white as a gamma-encoded component value (see
    // +[iTermCursor hdrCursorComponentValueForRequestedBrightness:headroom:]), and `fadeAlpha`,
    // the alpha Smooth Blink draws the cursor at (1 when it does not fade).
    //
    // The character is bold only while the cursor is brighter than white. Both renderers draw a
    // fading cursor as alpha times its white plus (1 - alpha) times what is under it, and the
    // same over a kitty image, where the cell's background is mixed toward the cursor's white
    // by the fade alpha. The HDR cursor is used only over a dark default background, so the
    // cursor's own part, alpha times its white, decides: when that is above white the cursor is
    // surely brighter than white, and the background cannot change the answer in one renderer
    // and not the other. A white that is not above white is never bold.
    @objc(isBoldForComponentValue:fadeAlpha:)
    static func isBold(componentValue: CGFloat, fadeAlpha: CGFloat) -> Bool {
        let alpha = max(0, min(1, fadeAlpha))
        return componentValue * alpha > 1
    }
}
