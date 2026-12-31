//
//  TmuxController+LiveResize.swift
//  iTerm2SharedARC
//

import Foundation

@objc
extension TmuxController {
    // While the user drags a window's edge, the window's size is the user's to set, and tmux tabs
    // with variable window sizes follow it: hidden ones keep their size in tmux until the drag ends
    // (see -sizeOfTabWaitsForLiveResize:), a newly selected one waits for tmux to answer, and a
    // newly opened one takes the window's size. Their layouts are stale meanwhile, so they must
    // not size the window (issue 13321). Without variable window sizes every tmux window has the
    // client's size, which follows the window as before.
    @objc(tabsShouldSizeWindow:)
    func tabsShouldSizeWindow(_ term: NSWindowController & iTermWindowController) -> Bool {
        return !(term.liveResizing && variableWindowSize)
    }
}
