//
//  RegularCursorVisibility.swift
//  iTerm2
//
//  Whether the regular cursor, as opposed to the copy mode cursor, is drawn. Both renderers ask
//  here, so the same things are hidden in each.
//

import Foundation

@objc(iTermRegularCursorVisibility)
final class RegularCursorVisibility: NSObject {
    // Whether the regular cursor is drawn, given `visible`, whether it would be drawn for every
    // other reason (the blink, focus, the cursor's row being on screen), and `copyMode`. In copy
    // mode only the copy mode cursor is drawn, so the regular cursor and everything drawn for it
    // (its shadow, the hollow box of a window that is not key, the key at a password prompt and
    // the character under a block cursor in the cursor's text color) are hidden.
    @objc(regularCursorIsVisible:inCopyMode:)
    static func isVisible(_ visible: Bool, inCopyMode copyMode: Bool) -> Bool {
        return visible && !copyMode
    }
}
