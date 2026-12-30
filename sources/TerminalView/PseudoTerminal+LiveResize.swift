//
//  PseudoTerminal+LiveResize.swift
//  iTerm2
//

import Foundation

// Fitting the window to its tabs, as opening or closing a tab does, must leave out tmux tabs while
// they follow the window's size (see -[TmuxController tabsShouldSizeWindow:]). Their layouts are
// stale during a drag, and fitting the window to them threw the drag away (issue 13321).
@objc
extension PseudoTerminal {
    @objc(tabShouldSizeWindow:)
    func tabShouldSizeWindow(_ tab: PTYTab) -> Bool {
        guard tab.isTmuxTab, let controller = tab.tmuxController() else {
            return true
        }
        return controller.tabsShouldSizeWindow(self)
    }
}
