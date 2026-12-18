//
//  TabMultiSelectionToggle.swift
//  iTerm2SharedARC
//
//  What a Cmd-click on a tab does to the tab bar's multiple selection. The tab
//  bar (PSMTabBarControl) holds the selection; this decides how it changes, so
//  the rules can be tested without a bar.
//
//  - The active tab stays as it is. It is one tab like the others: it can be in
//    the selection or out of it.
//  - A tab that isn't selected joins the selection. With no selection yet, the
//    selection starts from the active tab.
//  - A selected tab leaves it, the active tab included.
//  - Fewer than two selected tabs is no selection.
//

import Foundation

@objc(iTermTabMultiSelectionToggle)
final class TabMultiSelectionToggle: NSObject {
    /// The selected tabs in bar order after the click, empty if there is no
    /// selection afterwards, or nil when the click changes nothing: `clicked`
    /// isn't one of `barOrder`, or it is the active tab and nothing is selected.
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
        guard let clickedPosition = position(clicked) else {
            return nil
        }
        var selected = Set(selection.compactMap { position($0) })
        if selected.count < 2 {
            // No selection yet: it starts from the active tab.
            guard let activePosition = position(active) else {
                return nil
            }
            if clickedPosition == activePosition {
                return nil
            }
            selected = [activePosition]
        }
        if selected.contains(clickedPosition) {
            selected.remove(clickedPosition)
        } else {
            selected.insert(clickedPosition)
        }
        return selected.count < 2 ? [] : selected.sorted().map { barOrder[$0] }
    }
}
