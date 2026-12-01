//
//  TabMultiSelectionToggle.swift
//  iTerm2SharedARC
//
//  What a Cmd-click on a tab does to the tab bar's multiple selection, as in
//  Chrome. The tab bar (PSMTabBarControl) holds the selection; this decides
//  how it changes, so the rules can be tested without a bar.
//
//  - A tab that isn't selected joins the selection and becomes active. With no
//    selection yet, the selection starts from the active tab.
//  - A selected tab leaves it. If it was the active tab, the nearest selected
//    tab after it (or else before it) becomes active, so the active tab is
//    always selected.
//  - Fewer than two selected tabs is no selection.
//

import Foundation

@objc(iTermTabMultiSelectionToggle)
final class TabMultiSelectionToggle: NSObject {
    /// The selected tabs in bar order, or empty if the selection ended.
    @objc let selection: [NSObject]
    /// The tab to make active.
    @objc let activeItem: NSObject
    /// Where the next Shift-click's range starts.
    @objc let anchor: NSObject

    /// Returns nil when the click changes nothing: `clicked` isn't one of
    /// `barOrder`, or it is the active tab and nothing else is selected.
    ///
    /// - Parameters:
    ///   - clicked: The Cmd-clicked tab.
    ///   - barOrder: The tabs that can be selected, in bar order.
    ///   - selection: The current multiple selection, in any order. Fewer than
    ///     two means there is none.
    ///   - active: The active tab, if any.
    @objc init?(toggling clicked: NSObject,
                barOrder: [NSObject],
                selection: [NSObject],
                active: NSObject?) {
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
            selected = Set([position(active)].compactMap { $0 })
        }
        let activePosition = position(active)
        let newActivePosition: Int
        if selected.contains(clickedPosition) {
            if selected.count == 1 {
                // The only selected tab is the active one; it can't be deselected.
                return nil
            }
            selected.remove(clickedPosition)
            if activePosition == clickedPosition {
                let later = selected.filter { $0 > clickedPosition }.min()
                let earlier = selected.filter { $0 < clickedPosition }.max()
                guard let replacement = later ?? earlier else {
                    return nil
                }
                newActivePosition = replacement
            } else if let activePosition {
                newActivePosition = activePosition
            } else {
                return nil
            }
        } else {
            selected.insert(clickedPosition)
            newActivePosition = clickedPosition
        }
        self.selection = selected.count < 2 ? [] : selected.sorted().map { barOrder[$0] }
        self.activeItem = barOrder[newActivePosition]
        self.anchor = barOrder[newActivePosition]
        super.init()
    }
}
