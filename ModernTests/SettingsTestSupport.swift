//
//  SettingsTestSupport.swift
//  ModernTests
//
//  Helpers shared by tests that load the Settings window.
//

import AppKit
@testable import iTerm2SharedARC

enum SettingsPanes {
    /// Every settings pane view controller whose view is in the subtree of `view`, in view-tree
    /// order. Descends into unselected tab view items, whose views aren't in the subview tree.
    static func viewControllers(under view: NSView) -> [iTermPreferencesBaseViewController] {
        var result = [iTermPreferencesBaseViewController]()
        if let viewController = view.nextResponder as? iTermPreferencesBaseViewController {
            result.append(viewController)
        }
        for child in children(of: view) {
            result += viewControllers(under: child)
        }
        return result
    }

    /// View controllers of tab view items that aren't settings base view controllers (such as
    /// Advanced and Arrangements), in view-tree order.
    static func otherTabViewControllers(under view: NSView) -> [NSViewController] {
        var result = [NSViewController]()
        if let tabView = view as? NSTabView {
            for item in tabView.tabViewItems {
                if let itemView = item.view,
                   let viewController = itemView.nextResponder as? NSViewController,
                   !(viewController is iTermPreferencesBaseViewController) {
                    result.append(viewController)
                }
            }
        }
        for child in children(of: view) {
            result += otherTabViewControllers(under: child)
        }
        return result
    }

    /// The views to visit below `view`: a tab view's item views (selected or not) instead of
    /// its subviews, and every other view's subviews.
    static func children(of view: NSView) -> [NSView] {
        if let tabView = view as? NSTabView {
            return tabView.tabViewItems.compactMap { $0.view }
        }
        return view.subviews
    }

    /// Lets the run loop turn until `condition` holds, up to a fixed number of turns (not a
    /// time limit). Each turn polls once: it handles whatever is ready (main-queue blocks,
    /// sources, timers that are due) without waiting. Returns whether `condition` held.
    @discardableResult
    static func turnRunLoop(until condition: () -> Bool, maxTurns: Int = 100) -> Bool {
        for _ in 0..<maxTurns where !condition() {
            RunLoop.current.run(mode: .default, before: Date())
        }
        return condition()
    }
}
