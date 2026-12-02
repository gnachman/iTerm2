//
//  TabMultiSelectionToggle.swift
//  iTerm2SharedARC
//
//  What a Cmd-click on a tab does to the tab bar's multiple selection. The tab
//  bar (PSMTabBarControl) holds the selection; this decides how it changes, so
//  the rules can be tested without a bar.
//
//  - The active tab stays as it is and is always selected.
//  - A tab that isn't selected joins the selection. With no selection yet, the
//    selection starts from the active tab.
//  - A selected tab other than the active one leaves it.
//  - Cmd-clicking the active tab changes nothing.
//  - Fewer than two selected tabs is no selection.
//

import Foundation

@objc(iTermTabMultiSelectionToggle)
final class TabMultiSelectionToggle: NSObject {
    /// The selected tabs in bar order after the click, empty if the selection
    /// ended, or nil when the click changes nothing: `clicked` isn't one of
    /// `barOrder`, it is the active tab, or there is no active tab in the bar.
    ///
    /// - Parameters:
    ///   - clicked: The Cmd-clicked tab.
    ///   - barOrder: The tabs that can be selected, in bar order.
    ///   - selection: The current multiple selection, in any order. Fewer than
    ///     two means there is none.
    ///   - active: The active tab, if any.
    @objc(selectionAfterToggling:barOrder:selection:active:)
    static func selection(afterToggling clicked: NSObject,
                          barOrder: [NSObject],
                          selection: [NSObject],
                          active: NSObject?) -> [NSObject]? {
        func position(_ item: NSObject?) -> Int? {
            guard let item else {
                return nil
            }
            return barOrder.firstIndex { $0 === item }
        }
        guard let clickedPosition = position(clicked),
              let activePosition = position(active),
              clickedPosition != activePosition else {
            return nil
        }
        var selected = selection.count < 2 ? Set<Int>() : Set(selection.compactMap { position($0) })
        selected.insert(activePosition)
        if selected.contains(clickedPosition) {
            selected.remove(clickedPosition)
        } else {
            selected.insert(clickedPosition)
        }
        return selected.count < 2 ? [] : selected.sorted().map { barOrder[$0] }
    }
}
