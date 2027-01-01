//
//  PseudoTerminal+MultiTabActions.swift
//  iTerm2SharedARC
//
//  What a window does with several selected tabs: the
//  context menu of one of them closes, duplicates, pins, saves, or keeps them
//  all, Move N Tabs to New Window moves them together, and dragging them drops
//  them next to each other in a tab bar or tears them off into a new window.
//  The rules live in iTermTabSelectionTargets and iTermTabsToNewWindowPlan;
//  this carries them out.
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
                   comment: "Menu item that moves all the selected tabs to one new window. Shown in a tab’s context menu and in the Window menu when several tabs are selected. %ld is the number of selected tabs, always at least 2."),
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

    /// What iTermTabsToNewWindowPlan and iTermTabSelectionTargets need to know
    /// about each tab, in window order.
    @objc
    func tabMoveCandidates() -> [TabMoveCandidate] {
        return (tabs() ?? []).map { tab in
            TabMoveCandidate(groupID: tab.tabGroupID,
                             parentGroupID: tab.tabGroupParentID,
                             isPinned: tab.isPinned,
                             isTmux: tab.isTmuxTab)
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

    @objc(tabsAtWindowIndexes:)
    func tabs(atWindowIndexes indexes: [Int]) -> [PTYTab] {
        let allTabs = self.tabs() ?? []
        return indexes.compactMap { allTabs.indices.contains($0) ? allTabs[$0] : nil }
    }

    @objc(tabViewItemsAtWindowIndexes:)
    func tabViewItems(atWindowIndexes indexes: [Int]) -> [NSTabViewItem] {
        return tabs(atWindowIndexes: indexes).compactMap { $0.tabViewItem }
    }

    /// What the context menu of `tabViewItem` acts on: the selected tabs if it
    /// is one of several, or nil for it alone (see iTermTabSelectionTargets).
    @objc(selectionTargetsForClickedTabViewItem:)
    func selectionTargets(forClickedTabViewItem tabViewItem: NSTabViewItem) -> TabSelectionTargets? {
        let selectedItems = tabBarControl()?.multiSelectedTabViewItems ?? []
        guard selectedItems.contains(where: { $0 === tabViewItem }) else {
            return nil
        }
        return selectionTargets(forTabViewItems: selectedItems, clickedTabViewItem: tabViewItem)
    }

    /// The menu item's tabs are the ones selected when the menu opened. Tabs
    /// can close or move away while it is open, so this uses only the ones
    /// still here.
    @objc(selectionTargetsForTabViewItems:clickedTabViewItem:)
    func selectionTargets(forTabViewItems items: [NSTabViewItem],
                          clickedTabViewItem clickedItem: NSTabViewItem?) -> TabSelectionTargets? {
        let allTabs = tabs() ?? []
        guard let clickedTab = clickedItem?.identifier as? PTYTab,
              let clickedIndex = allTabs.firstIndex(where: { $0 === clickedTab }) else {
            return nil
        }
        return TabSelectionTargets(windowTabs: tabMoveCandidates(),
                                   selectedIndexes: windowIndexes(of: tabsForTabViewItems(items)),
                                   clickedIndex: clickedIndex)
    }

    /// For a menu item whose represented object is the selected tab view
    /// items. Whichever one was right-clicked doesn't matter to these actions.
    @objc(selectionTargetsForMenuItem:)
    func selectionTargets(forMenuItem sender: Any?) -> TabSelectionTargets? {
        guard let items = (sender as? NSMenuItem)?.representedObject as? [NSTabViewItem] else {
            return nil
        }
        let tabs: [PTYTab] = tabsForTabViewItems(items)
        return selectionTargets(forTabViewItems: items, clickedTabViewItem: tabs.first?.tabViewItem)
    }

    // MARK: - Close

    /// Close N Tabs, from the context menu of one of several selected tabs. It
    /// asks first as closing several tabs does (Close Other Tabs, Close Group).
    @objc(closeSelectedTabs:)
    func closeSelectedTabs(_ sender: Any?) {
        guard let items = (sender as? NSMenuItem)?.representedObject as? [NSTabViewItem] else {
            return
        }
        closeTabs(tabsForTabViewItems(items),
                  confirmWith: String(localized: "PseudoTerminal.CloseSelectedTabsPrompt",
                                      defaultValue: "Close the selected tabs?",
                                      comment: "Confirmation prompt for closing all the selected tabs"),
                  skippingPinned: false,
                  alwaysConfirm: false,
                  beforeClosing: nil)
    }

    /// Close Other Tabs, from the context menu of one of several selected
    /// tabs: keeps every selected tab. The tab on show closes too if it isn't
    /// selected or pinned. Then the first selected tab is shown, once the user
    /// has confirmed and before anything closes: closing the tab on show first
    /// would switch to a neighbor, which could be a collapsed group (selecting
    /// it expands the group) or a pinned tab that wasn't selected, and a tmux
    /// tab closes only later, so that couldn't be put right afterwards.
    @objc(closeTabsOutsideSelection:)
    func closeTabsOutsideSelection(_ sender: Any?) {
        if isSearchingTabBar() {
            // It would close tabs the search hides. The menu item is disabled.
            return
        }
        guard let targets = selectionTargets(forMenuItem: sender) else {
            return
        }
        let kept = tabs(atWindowIndexes: targets.indexes)
        let closing = tabs(atWindowIndexes: targets.otherIndexes)
        let activeCloses = currentTab().map { active in
            !active.isPinned && closing.contains { $0 === active }
        } ?? false
        let showFirstKeptTab: (() -> Void)? = activeCloses ? { [weak self] in
            self?.showFirstTab(of: kept)
        } : nil
        closeTabs(closing,
                  confirmWith: String(localized: "PseudoTerminal.CloseOtherTabsPrompt",
                                      defaultValue: "Close all other tabs?",
                                      comment: "Confirmation prompt for closing every tab except the one that was clicked, or except the selected tabs when several are selected"),
                  skippingPinned: true,
                  alwaysConfirm: false,
                  beforeClosing: showFirstKeptTab)
    }

    /// Show the first of `candidates` still in this window.
    private func showFirstTab(of candidates: [PTYTab]) {
        let remaining = tabs() ?? []
        if let first = candidates.first(where: { tab in remaining.contains { $0 === tab } }),
           let item = first.tabViewItem {
            contentView.tabView.selectTabViewItem(item)
        }
    }

    // MARK: - Duplicate

    /// Duplicate N Tabs, from the context menu of one of several selected tabs.
    @objc(duplicateSelectedTabs:)
    func duplicateSelectedTabs(_ sender: Any?) {
        if layoutLocked {
            RLog("Layout is locked, refusing to duplicate tabs")
            return
        }
        guard let targets = selectionTargets(forMenuItem: sender), targets.canDuplicate else {
            return
        }
        duplicateTabs(with: targets)
    }

    /// Copies of the selected tabs go after them, in the same order, as when
    /// duplicating one tab with its copy next to it (see
    /// iTermTabSelectionTargets). If duplicated tabs don't open next to the
    /// original, the copies go, in the same order, where one copy would:
    /// wherever new tabs go.
    @objc(duplicateTabsWithTargets:)
    func duplicateTabs(with targets: TabSelectionTargets) {
        let sources = tabs(atWindowIndexes: targets.indexes)
        RLog("Duplicate \(sources.count) selected tabs")
        let destination = iTermController.sharedInstance().windowControllerForNewTab(
            withProfile: currentSession()?.profile,
            candidate: self,
            respectTabbingMode: false)
        if destination !== self {
            // The profile opens new tabs in new windows, so each copy gets its
            // own, as for one tab.
            for source in sources {
                createDuplicate(of: source)
            }
            return
        }
        var index = (iTermAdvancedSettingsModel.duplicatedTabsOpenAdjacentToOriginal()
                     ? targets.duplicateInsertionIndex
                     : Int(indexForNewTabAtAutomaticallyDeterminedLocation))
        tabBarControl()?.clearTabMultiSelection()
        var copies: [PTYTab] = []
        for source in sources {
            var arrangement: [AnyHashable: Any] = source.arrangementForDuplication() ?? [:]
            if (source.tabGroupID ?? "").isEmpty {
                // A grouped copy takes its group's pinned state when it joins below.
                arrangement = PTYTab.arrangement(arrangement, settingPinned: targets.copiesArePinned)
            }
            guard let copy = openTab(withArrangement: arrangement,
                                     named: nil,
                                     hasFlexibleView: false,
                                     viewMap: nil,
                                     sessionMap: nil,
                                     partialAttachments: nil,
                                     options: [PTYSessionArrangementOptionsForDuplication: true,
                                               iTermOpenTabArrangementInsertionIndexKey: index]) else {
                continue
            }
            copies.append(copy)
            index = Int(self.index(of: copy)) + 1
        }
        // As -createDuplicateOfTab: does for one copy: it joins its tab's
        // group, which moves it into the group if it isn't next to it.
        for copy in copies where !(copy.tabGroupID ?? "").isEmpty {
            reconcileTabGroupDefinition(for: copy)
        }
        updateTabColors()
        tabsDidReorder()
        expandTabGroupIfSelectedTabIsCollapsed()
    }

    // MARK: - Save as Window Arrangement

    /// Save N Tabs as Window Arrangement…, from the context menu of one of
    /// several selected tabs.
    @objc(saveSelectedTabsAsWindowArrangement:)
    func saveSelectedTabsAsWindowArrangement(_ sender: Any?) {
        guard let targets = selectionTargets(forMenuItem: sender),
              let arrangement = arrangement(for: targets) else {
            return
        }
        WindowArrangements.name(forNewArrangement: { name in
            if let name {
                WindowArrangements.setArrangement([arrangement], withName: name)
            }
        })
    }

    /// One window holding the selected tabs, in order. A tab keeps its group
    /// only if the whole group is selected, as when moving the tabs to a new
    /// window, so opening the arrangement never puts a group in two windows.
    @objc(arrangementForSelectionTargets:)
    func arrangement(for targets: TabSelectionTargets) -> [AnyHashable: Any]? {
        let tabs = self.tabs(atWindowIndexes: targets.indexes)
        guard var result = arrangement(with: tabs,
                                       includingContents: false,
                                       representsThisWindow: false) else {
            return nil
        }
        let tabArrangements = result[TERMINAL_ARRANGEMENT_TABS] as? [[AnyHashable: Any]] ?? []
        if tabArrangements.count != tabs.count {
            RLog("Arrangement of \(tabs.count) selected tabs has \(tabArrangements.count) tabs")
            return nil
        }
        result[TERMINAL_ARRANGEMENT_TABS] = tabArrangements.enumerated().map { i, tabArrangement in
            switch targets.groupAction(at: i) {
            case .notGrouped, .keepGroup:
                return tabArrangement
            case .leaveParentGroup:
                return PTYTab.arrangementRemovingTabGroupParent(tabArrangement)
            case .leaveGroup:
                return PTYTab.arrangementRemovingTabGroup(tabArrangement)
            }
        }
        // The window-wide index of the active tab would select the wrong tab,
        // or none, among the saved ones. Select the active tab if it is saved,
        // and otherwise the first saved tab.
        result[TERMINAL_ARRANGEMENT_SELECTED_TAB_INDEX] = tabs.firstIndex { $0 === currentTab() } ?? 0
        return result
    }

    // MARK: - Pin and Unpin

    /// Pin or Unpin N Tabs, from the context menu of one of several selected
    /// tabs. Each tab is pinned or unpinned as Pin Tab does, with its whole
    /// group.
    @objc(toggleSelectedTabsPinned:)
    func toggleSelectedTabsPinned(_ sender: Any?) {
        if isSearchingTabBar() || tabBarHidesTabGroups() {
            // As for -togglePinTab:. The menu item is disabled.
            return
        }
        guard let rep = (sender as? NSMenuItem)?.representedObject as? [String: Any],
              let items = rep["tabs"] as? [NSTabViewItem],
              let targets = selectionTargets(forTabViewItems: items,
                                             clickedTabViewItem: rep["clicked"] as? NSTabViewItem),
              targets.canTogglePinned else {
            return
        }
        // Pinning moves tabs, so find them all first.
        let changing = tabs(atWindowIndexes: targets.pinOrder)
        tabBarControl()?.clearTabMultiSelection()
        // An earlier tab's group may have taken this one along.
        for tab in changing where tab.isPinned != targets.pins {
            setPinned(targets.pins, forTabAndItsGroup: tab)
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
        moveTabsToNewWindow(tabs, topLeft: nil)
    }

    /// As moveTabsToNewWindow(_:), with the new window's top left corner at
    /// `topLeft` when it is given, as where tabs dragged out of the tab bar
    /// were dropped.
    private func moveTabsToNewWindow(_ tabs: [PTYTab], topLeft: NSPoint?) {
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
        showRemainingTab(insteadOf: moving)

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
        if let topLeft {
            dest.window?.setFrameTopLeftPoint(topLeft)
        }
        dest.tabsDidReorder()
        dest.settleTabGroupCollapsedStateAfterReorder()
        dest.contentView.tabBarControl.updateWithoutAnimation()
        dest.window?.makeKeyAndOrderFront(nil)

        updateTabColors()
        // Keep each group that lost members in one block.
        tabsDidReorder()
    }

    /// If the active tab is one of `moving`, show a tab that stays before any
    /// tab leaves. Otherwise each removal would let the tab view select a
    /// neighbor, which could be another tab about to move or one in a collapsed
    /// group, and selecting a tab expands its group and clears its new-output
    /// mark. The nearest tab that stays is shown, picked as the tab view would
    /// pick one (in the order the bar shows), preferring one that no collapsed
    /// group hides. With the setting to select the most recently used tab
    /// when closing one, that tab is shown instead.
    private func showRemainingTab(insteadOf moving: [PTYTab]) {
        let allTabs = tabs() ?? []
        guard let active = currentTab(),
              let activeIndex = allTabs.firstIndex(where: { $0 === active }),
              moving.contains(where: { $0 === active }) else {
            return
        }
        if iTermAdvancedSettingsModel.selectMostRecentTabAfterClosingTab(),
           let item = contentView.tabView.mostRecentlyUsedTabViewItem(excluding: moving.compactMap { $0.tabViewItem }) {
            DLog("Show the most recently used tab, \(item), before moving the active tab \(active) away")
            contentView.tabView.selectTabViewItem(item)
            return
        }
        let stays = allTabs.map { tab in !moving.contains { $0 === tab } }
        let preferLeft = iTermAdvancedSettingsModel.moveLeftAfterClosingTab()
        func nearest(_ eligible: [Bool]) -> Int? {
            let index = replacementIndex(forTabAt: activeIndex,
                                         eligible: eligible,
                                         preferLeft: preferLeft)
            return index == NSNotFound ? nil : index
        }
        // A bar with sections shows no groups, so selecting there expands
        // none.
        let preferred: Int? = if tabBarHidesTabGroups() {
            nil
        } else {
            nearest(zip(allTabs, stays).map { tab, stays in stays && !tab.tabGroupHidden })
        }
        guard let index = preferred ?? nearest(stays),
              let item = allTabs[index].tabViewItem else {
            return
        }
        DLog("Show \(allTabs[index]) before moving the active tab \(active) away")
        contentView.tabView.selectTabViewItem(item)
    }

    // MARK: - Drag

    /// A drag that starts on a selected tab takes the whole selection only if
    /// the drop handlers below could move it. During a search hidden tabs
    /// could split a group, so the drag moves just the pressed tab, which can
    /// leave a searched window. A locked window can't start a drag. Tabs
    /// dragged from a sorted bar can go to another window but snap back in
    /// their own (-tabView:shouldDropTabViewItem:inTabBar:moveSourceWindow:).
    @objc(tabView:shouldDragTabViewItems:fromTabBar:)
    func tabView(_ tabView: NSTabView,
                 shouldDragTabViewItems items: [NSTabViewItem],
                 fromTabBar tabBarControl: PSMTabBarControl) -> Bool {
        let tabs = tabsForTabViewItems(items) ?? []
        return (!layoutLocked &&
                !isSearchingTabBar() &&
                tabs.count >= 2 &&
                !tabs.contains(where: { $0.isPinned }))
    }

    /// Selected tabs dragged together out of the tab bar and dropped outside
    /// any tab bar go to a new window where they were dropped, as Move N Tabs
    /// to New Window would move them.
    @objc(tabView:tearOffTabViewItems:atScreenPoint:)
    func tabView(_ tabView: NSTabView,
                 tearOffTabViewItems items: [NSTabViewItem],
                 atScreenPoint screenPoint: NSPoint) {
        moveTabsToNewWindow(tabsForTabViewItems(items), topLeft: screenPoint)
    }

    /// Selected tabs dragged together and dropped on a tab bar, this window's
    /// or another's, end up next to each other there, in window order, before
    /// `anchor` (at the end if nil). Dropped inside a group, named by
    /// `groupID`, they all join it, as a single tab dropped there would.
    /// Otherwise a tab keeps its group only if the whole group moves, as for
    /// Move N Tabs to New Window. The tab on show stays on show if it moved,
    /// and in another window the first moved tab is shown otherwise. A sorted
    /// bar shows tabs out of the window's order, so tabs dropped in another
    /// window's sorted bar go last there (or last in the group they join),
    /// and tabs dropped in their own sorted bar stay put. A bar with sections
    /// shows no groups, so tabs dropped there join none.
    @objc(tabView:dropTabViewItems:inTabBar:beforeTabViewItem:joiningGroupWithID:)
    func tabView(_ tabView: NSTabView,
                 dropTabViewItems items: [NSTabViewItem],
                 inTabBar destTabBar: PSMTabBarControl,
                 beforeTabViewItem anchor: NSTabViewItem?,
                 joiningGroupWithID groupID: String?) {
        guard !layoutLocked,
              let dest = terminal(forTabBar: destTabBar),
              !dest.layoutLocked,
              !isSearchingTabBar(), !dest.isSearchingTabBar(),
              !(dest === self && tabBarIsSorted()) else {
            return
        }
        let anchor = dest.tabBarIsSorted() ? nil : anchor
        let groupID = dest.tabBarHidesTabGroups() ? nil : groupID
        let allTabs = self.tabs() ?? []
        let indexes = windowIndexes(of: tabsForTabViewItems(items)).sorted()
        let moving = indexes.map { allTabs[$0] }
        guard moving.count >= 2, !moving.contains(where: { $0.isPinned }) else {
            return
        }
        let joining = (groupID?.isEmpty ?? true) ? nil : groupID
        RLog("Dropping \(moving.count) dragged tabs in \(dest === self ? "the same" : "another") window, joining group \(joining ?? "(none)")")
        tabBarControl()?.clearTabMultiSelection()
        // Tabs that join a group leave theirs anyway.
        let actions = joining == nil ? TabGroupMoveAction.actions(for: indexes, of: tabMoveCandidates()) : []
        for (tab, action) in zip(moving, actions) {
            switch action {
            case .notGrouped, .keepGroup:
                break
            case .leaveParentGroup:
                // The sub-group leaves its parent behind, so it is top-level now.
                tab.clearGroupParent()
            case .leaveGroup:
                // Part of its group stays behind.
                tab.tabGroupID = nil
                reconcileTabGroupDefinition(for: tab)
            }
        }
        if dest === self {
            reorderDroppedTabs(moving, before: anchor, joining: joining)
        } else {
            moveDroppedTabs(moving, to: dest, before: anchor, joining: joining)
        }
    }

    /// Put the dropped `moving` tabs, now in this window, in the group they
    /// were dropped inside, as
    /// -didDonateTab:toWindowController:joiningGroupWithID: does for one tab.
    /// Call it before -applyTabOrder: or -tabsDidReorder, which would
    /// otherwise move them out of the group's run to keep its tabs together.
    private func joinDroppedTabs(_ moving: [PTYTab], toGroupWithID groupID: String?) {
        guard let groupID else {
            return
        }
        for tab in moving {
            resolveDroppedTabGroupMembership(tab, insideGroupWithID: groupID, placedInDisplayOrder: true)
        }
    }

    /// Put `moving` next to each other before `anchor` in this window, as
    /// -reorderGroupTabs:beforeTabViewItem: does for a group.
    private func reorderDroppedTabs(_ moving: [PTYTab], before anchor: NSTabViewItem?, joining groupID: String?) {
        let order = tabOrder(moving: moving, before: anchor)
        performWithTabGroupAutoExpandSuppressed {
            // Before the reorder, which keeps each group's tabs together.
            joinDroppedTabs(moving, toGroupWithID: groupID)
            applyTabOrder(order)
            tabsDidReorder()
            // The tab bar put the tabs back where they started before the
            // drop, so an animated update would slide them from there.
            contentView.tabBarControl.updateWithoutAnimation()
        }
        settleTabGroupCollapsedStateAfterReorder()
        updateTabColors()
    }

    /// Move `moving` to `dest`, next to each other before `anchor`, as
    /// -moveTabGroup:members:toTerminal:atIndex:parentGroupID: does for a
    /// group.
    private func moveDroppedTabs(_ moving: [PTYTab],
                                 to dest: PseudoTerminal,
                                 before anchor: NSTabViewItem?,
                                 joining groupID: String?) {
        let destTabs = dest.tabs() ?? []
        var index = Int32(destTabs.count)
        if let anchorTab = anchor?.identifier as? PTYTab,
           let anchorIndex = destTabs.firstIndex(where: { $0 === anchorTab }) {
            index = Int32(anchorIndex)
        }
        let shown = moving.first { $0 === currentTab() } ?? moving.first
        showRemainingTab(insteadOf: moving)
        dest.performWithTabGroupAutoExpandSuppressed {
            for tab in moving {
                // Holding the item keeps it alive between the windows.
                let item = tab.tabViewItem
                if let item {
                    self.contentView.tabView.removeTabViewItem(item)
                }
                dest.insert(tab, at: index)
                index += 1
            }
            dest.joinDroppedTabs(moving, toGroupWithID: groupID)
        }
        if let item = shown?.tabViewItem {
            dest.tabView().selectTabViewItem(item)
        }
        dest.fitWindowToTabs()
        dest.window?.makeKeyAndOrderFront(nil)
        dest.tabsDidReorder()
        dest.settleTabGroupCollapsedStateAfterReorder()
        // Inserting the tabs one at a time animated the destination through
        // each tab count. Snap straight to the final layout.
        dest.contentView.tabBarControl.updateWithoutAnimation()
        // Moving every tab out empties this window; close it rather than
        // leaving a tabless window behind.
        if numberOfTabs() == 0 {
            window?.close()
            return
        }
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
