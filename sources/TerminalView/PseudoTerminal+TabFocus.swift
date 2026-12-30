//
//  PseudoTerminal+TabFocus.swift
//  iTerm2
//

import AppKit

extension PseudoTerminal {
    // NSTabView remembers the first responder of a tab it switches away from and makes it first
    // responder again when the tab is reselected, before the delegate hears that the tab was
    // selected. The tab's active session can change while it is in the background, as when tmux
    // makes a zoomed float active after attaching. The remembered view would then become first
    // responder, briefly make its own session active, and in tmux select its pane, which unzooms
    // the window. -tabView:didSelectTabViewItem: focuses the active session anyway, so take focus
    // out of the tab being left and NSTabView has nothing to restore.
    @objc(forgetFocusInTabLeftByTabView:)
    func forgetFocusInTabLeft(by tabView: NSTabView) {
        guard let window,
              let leaving = tabView.selectedTabViewItem?.view,
              let responder = window.firstResponder as? NSView,
              responder.isDescendant(of: leaving) else {
            return
        }
        DLog("Take focus from \(responder) in the tab being left")
        window.makeFirstResponder(nil)
    }
}
