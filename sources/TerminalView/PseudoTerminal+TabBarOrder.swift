//
//  PseudoTerminal+TabBarOrder.swift
//  iTerm2SharedARC
//
//  What the vertical tab bar's order (see TabBarOrder) means for the window:
//  whether its tab groups are shown, and where Move Tab can go.
//

import Foundation

@objc
extension PseudoTerminal {
    /// Whether the bar has a band at its top for the search field and the
    /// order buttons. Only a vertical bar has one, and an advanced setting
    /// hides it. Without the band there is no search and no order, since
    /// nothing in the bar could end the one or change the other.
    @objc func tabBarHasSearchBand() -> Bool {
        return tabBarIsVertical() && !iTermAdvancedSettingsModel.hideTabBarSearchField()
    }

    /// Whether the bar shows sections in place of the window's tab groups.
    /// With no grouping, a sorted bar still shows the groups, sorting within
    /// each.
    @objc func tabBarHidesTabGroups() -> Bool {
        return tabBarIsSorted() && tabBarOrderController().hidesTabGroups
    }

    /// The window's order after moving `tab` one step in a sorted bar, or nil
    /// if no shown tab can trade places with it.
    @objc(sortedTabBarMoveOrderForTab:offset:)
    func sortedTabBarMoveOrder(for tab: PTYTab, offset: Int) -> [Int]? {
        let tabs = self.tabs() ?? []
        guard let index = tabs.firstIndex(where: { $0 === tab }) else {
            return nil
        }
        var visible = tabBarSearchResult(for: tabs).hidden.map { !$0 }
        if visible.indices.contains(index) && !visible[index] {
            // Move Tab ends a search that hides the current tab before it
            // moves (-moveTabLeft:, -moveTabRight:), so every tab will be shown.
            visible = Array(repeating: true, count: visible.count)
        }
        return TabBarOrder.moveOrder(result: tabBarOrderResult(for: tabs, store: false),
                                     visible: visible,
                                     selectedIndex: index,
                                     offset: offset)
    }

    /// Whether Move Tab Left or Right would move the current tab. In a sorted
    /// bar it can't when no shown tab shares its place in the sort.
    @objc(canMoveCurrentTabByOffset:)
    func canMoveCurrentTab(byOffset offset: Int) -> Bool {
        guard contentView.tabView.numberOfTabViewItems >= 2 else {
            return false
        }
        guard tabBarIsSorted() else {
            return true
        }
        guard let tab = currentTab() else {
            return false
        }
        return sortedTabBarMoveOrder(for: tab, offset: offset) != nil
    }
}
