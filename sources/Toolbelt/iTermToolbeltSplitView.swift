//
//  iTermToolbeltSplitView.swift
//  iTerm2
//
//  Created by George Nachman on 7/5/15.
//

import AppKit

// The split view that stacks the toolbelt's tools. It inherits from
// PTYSplitView for its delegate callbacks, and draws its dividers in the
// color its owner sets instead of the one PTYSplitView computes.
@objc(iTermToolbeltSplitView)
class iTermToolbeltSplitView: PTYSplitView {
    private var dividerColorStorage: NSColor?

    // NSSplitView declares this property nonnull, so the getter cannot
    // return nil. Until the owner sets a color, it returns the color
    // PTYSplitView would use.
    override var dividerColor: NSColor {
        get {
            return dividerColorStorage ?? super.dividerColor
        }
        set {
            dividerColorStorage = newValue.copy() as? NSColor
            needsDisplay = true
        }
    }
}
