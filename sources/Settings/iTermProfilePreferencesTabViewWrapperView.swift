//
//  iTermProfilePreferencesTabViewWrapperView.swift
//  iTerm2
//
//  Created by George Nachman on 2/9/19.
//

import AppKit

/// The view in the Settings window's Profiles tab that holds the profile
/// editor's tab view. Whenever its superview resizes, it gives the tab view
/// its own bounds, but never narrower than 565 points, so that the tab view's
/// controls are not squeezed when the window is narrow. The tab view then
/// extends past the wrapper's right edge.
@objc(iTermProfilePreferencesTabViewWrapperView)
class iTermProfilePreferencesTabViewWrapperView: NSView {
    /// The wrapped tab view, connected by the nib through key-value coding
    /// under the key `_tabView`. It is nil in a wrapper that was not loaded
    /// from the nib.
    @IBOutlet var _tabView: NSView?

    override func resize(withOldSuperviewSize oldSize: NSSize) {
        // The superclass applies this view's autoresizing mask first, so the
        // bounds read below already have the new size.
        super.resize(withOldSuperviewSize: oldSize)
        var tabFrame = bounds
        // The width is the first argument so that a NaN width is kept rather
        // than replaced by the minimum.
        tabFrame.size.width = max(tabFrame.size.width, 565)
        _tabView?.frame = tabFrame
    }
}
