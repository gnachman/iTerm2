//
//  PseudoTerminal+MultiTabActions.swift
//  iTerm2SharedARC
//
//  What a window does with several selected tabs (Shift-clicked): Move N Tabs
//  to New Window moves them together. The rules live in
//  iTermTabsToNewWindowPlan; this carries them out.
//

import AppKit

extension PseudoTerminal {
    // MARK: - Titles

    /// The Window menu's Move Selected Tabs to New Window item's title while it
    /// is disabled. While several tabs are selected it names how many instead.
    @objc(titleForMovingSelectedTabsToNewWindow)
    static func titleForMovingSelectedTabsToNewWindow() -> String {
        return String(localized: "PseudoTerminal.MoveSelectedTabsToNewWindow",
                      defaultValue: "Move Selected Tabs to New Window",
                      comment: "Window menu item that moves the selected tabs to one new window, shown disabled while fewer than two tabs are selected. With a selection it names how many tabs it moves instead (see PseudoTerminal.MoveTabsToNewWindow).")
    }

    @objc(titleForMovingTabsToNewWindow:)
    func titleForMovingTabsToNewWindow(_ count: Int) -> String {
        return String.localizedStringWithFormat(
            String(localized: "PseudoTerminal.MoveTabsToNewWindow",
                   defaultValue: "Move %ld Tabs to New Window",
                   comment: "Menu item that moves all the selected tabs to one new window. Shown in a tab’s context menu and in the Window menu when several tabs were selected by Shift-clicking. %ld is the number of selected tabs, always at least 2."),
            count)
    }

    // MARK: - Which tabs

    /// How -moveTabsToNewWindow: would move `tabs`, or nil if it wouldn't (see
    /// iTermTabsToNewWindowPlan).
    @objc(planForMovingTabsToNewWindow:)
    func planForMovingTabsToNewWindow(_ tabs: [PTYTab]) -> TabsToNewWindowPlan? {
        if layoutLocked || isSearchingTabBar() {
            // A search could hide members of a group that would otherwise move whole.
            return nil
        }
        let allTabs = self.tabs() ?? []
        let activeIndex = allTabs.firstIndex { $0 === currentTab() } ?? -1
        return TabsToNewWindowPlan(windowTabs: tabMoveCandidates(),
                                   selectedIndexes: windowIndexes(of: tabs),
                                   activeIndex: activeIndex)
    }

    /// What iTermTabsToNewWindowPlan needs to know about each tab, in window
    /// order.
    @objc
    func tabMoveCandidates() -> [TabMoveCandidate] {
        return (tabs() ?? []).map { tab in
            TabMoveCandidate(groupID: tab.tabGroupID,
                             parentGroupID: tab.tabGroupParentID,
                             isPinned: tab.isPinned)
        }
    }

    /// The window indexes of those of `tabs` still in this window.
    @objc(windowIndexesOfTabs:)
    func windowIndexes(of tabs: [PTYTab]) -> [Int] {
        let allTabs = self.tabs() ?? []
        return tabs.compactMap { tab in
            allTabs.firstIndex { $0 === tab }
        }
    }

    // MARK: - Move to New Window

    /// Move N Tabs to New Window, from a tab's context menu (which carries the
    /// selected tabs) or the Window menu (which acts on the current selection).
    @objc(moveSelectedTabsToNewWindow:)
    @IBAction func moveSelectedTabsToNewWindow(_ sender: Any?) {
        let items = ((sender as? NSMenuItem)?.representedObject as? [NSTabViewItem]
                     ?? tabBarControl()?.multiSelectedTabViewItems
                     ?? [])
        // Tabs can close or move away while the menu is open, so this uses
        // only the ones still here.
        moveTabsToNewWindow(tabsForTabViewItems(items))
    }

    /// Move `tabs`, in window order, into one new window, the way a whole
    /// group is torn off (-tearOffTabGroup:members:atScreenPoint:): the first
    /// tab makes the window and the rest follow it. A tab keeps its group only
    /// if the whole group moves. The new window becomes key with the active
    /// tab still active.
    @objc(moveTabsToNewWindow:)
    func moveTabsToNewWindow(_ tabs: [PTYTab]) {
        guard let plan = planForMovingTabsToNewWindow(tabs) else {
            return
        }
        let allTabs = self.tabs() ?? []
        let moving = plan.indexes.map { allTabs[$0] }
        guard let first = moving.first else {
            return
        }
        let activeTab = moving[plan.activePosition]
        RLog("Moving \(moving.count) selected tabs to a new window")
        tabBarControl()?.clearTabMultiSelection()

        guard let dest = it_moveTab(toNewWindow: first,
                                    ungroup: plan.groupAction(at: 0) == .leaveGroup) else {
            return
        }
        // As in -tearOffTabGroup:members:atScreenPoint:, once the window exists
        // and before the rest follow.
        for (i, tab) in moving.enumerated() where plan.groupAction(at: i) == .leaveParentGroup {
            // The sub-group leaves its parent behind, so it is top-level now.
            tab.clearGroupParent()
        }
        dest.performWithTabGroupAutoExpandSuppressed {
            var index: Int32 = 1
            for (i, tab) in moving.enumerated().dropFirst() {
                if plan.groupAction(at: i) == .leaveGroup && tab.tabGroupID != nil {
                    // Its group is staying here, at least in part (as in
                    // -it_moveTabToNewWindow:ungroup:).
                    tab.tabGroupID = nil
                    self.reconcileTabGroupDefinition(for: tab)
                }
                // Holding the item keeps it alive between the windows.
                let item = tab.tabViewItem
                if let item {
                    self.contentView.tabView.removeTabViewItem(item)
                }
                dest.insert(tab, at: index)
                index += 1
            }
        }
        if let item = activeTab.tabViewItem {
            dest.tabView().selectTabViewItem(item)
        }
        dest.fitWindowToTabs()
        dest.tabsDidReorder()
        dest.settleTabGroupCollapsedStateAfterReorder()
        dest.contentView.tabBarControl.updateWithoutAnimation()
        dest.window?.makeKeyAndOrderFront(nil)

        updateTabColors()
        // Keep each group that lost members in one block.
        tabsDidReorder()
    }

    /// The Window menu's item names how many tabs it would move, and says
    /// “Move Selected Tabs to New Window” while it is disabled (as does
    /// iTermApplicationDelegate when no terminal window validates it). A
    /// context menu's item already has its count.
    @objc(validateMoveSelectedTabsToNewWindowMenuItem:)
    func validateMoveSelectedTabsToNewWindowMenuItem(_ item: NSMenuItem) -> Bool {
        let contextItems = item.representedObject as? [NSTabViewItem]
        let items = contextItems ?? tabBarControl()?.multiSelectedTabViewItems ?? []
        let plan = planForMovingTabsToNewWindow(tabsForTabViewItems(items))
        if contextItems != nil {
            return plan != nil
        }
        if let plan {
            item.title = titleForMovingTabsToNewWindow(plan.indexes.count)
        } else {
            item.title = PseudoTerminal.titleForMovingSelectedTabsToNewWindow()
        }
        return plan != nil
    }
}
