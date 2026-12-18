//
//  iTermStatusBarViewController+Emptiness.swift
//  iTerm2SharedARC
//

import Foundation

extension iTermStatusBarViewController {
    /// Call this when a component may have become empty or stopped being empty without changing
    /// its size. Layout is what hides empty components, and nothing else would cause one.
    @objc func componentEmptinessDidChange() {
        guard isViewLoaded else {
            // Loading the view does a layout.
            return
        }
        DLog("Component emptiness changed. Layout needed for \(self)")
        view.needsLayout = true
    }
}
