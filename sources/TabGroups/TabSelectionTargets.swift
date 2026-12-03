//
//  TabSelectionTargets.swift
//  iTerm2SharedARC
//
//  What a tab's context menu acts on when it was opened on one of several
//  selected tabs: Close, Duplicate, Close Other Tabs,
//  Save as Window Arrangement, Pin or Unpin, and Tab Color then act on the
//  whole selection, in window order. The window (PseudoTerminal) does the
//  work; this decides it, so the rules can be tested without windows.
//
//  - The menu acts on the selection only when at least two tabs are selected
//    and the right-clicked tab is one of them. Otherwise it acts on the
//    right-clicked tab alone, as it always has, and the selection stays.
//  - The selection need not include the tab on show. Nothing here depends on
//    which tab that is.
//  - Close Other Tabs closes every tab that isn't selected, except pinned
//    tabs (as it does for one tab), the tab on show included.
//  - Copies go after the last selected tab, in the same order, but never
//    inside a group: if the last selected tab is in a group, after the group.
//    A copy is pinned only if every selected tab is pinned, since an unpinned
//    tab can't come before a pinned one. A copy stays in its tab's group, as
//    when duplicating one tab.
//  - Tmux tabs can't be duplicated or pinned, so a selection that holds one
//    offers neither.
//  - Pin or Unpin follows the right-clicked tab: if it is pinned the selected
//    tabs are unpinned, and otherwise they are pinned. Each takes the rest of
//    its top-level group along, as Pin Tab does, unless the group holds a tmux
//    tab, and then the group stays as it is. The menu item counts the tabs
//    that change.
//  - A saved arrangement keeps a tab's group only if all of the group is
//    selected. A sub-group selected without all of its parent group becomes a
//    top-level group (as when moving the selected tabs to a new window).
//

import Foundation

@objc(iTermTabSelectionTargets)
final class TabSelectionTargets: NSObject {
    /// The window indexes of the selected tabs, in window order.
    @objc let indexes: [Int]
    /// The window indexes of the tabs Close Other Tabs closes, in window order.
    @objc let otherIndexes: [Int]
    /// Whether the selected tabs can be duplicated (none is a tmux tab).
    @objc let canDuplicate: Bool
    /// The window index at which to insert the first copy.
    @objc let duplicateInsertionIndex: Int
    /// Whether copies of tabs that aren't in a group are pinned.
    @objc let copiesArePinned: Bool
    /// Whether the selected tabs can be pinned or unpinned: none is a tmux tab,
    /// and at least one tab would change.
    @objc let canTogglePinned: Bool
    /// True to pin the selected tabs, false to unpin them.
    @objc let pins: Bool
    /// The window indexes of the selected tabs whose pinned state changes, in
    /// the order to change them so they keep their order: pinning goes left to
    /// right and unpinning right to left, as each tab moves to the boundary.
    @objc let pinOrder: [Int]
    /// How many tabs Pin or Unpin changes: the selected tabs not yet in the
    /// new state, with the rest of their top-level groups.
    @objc let pinChangeCount: Int
    private let groupActions: [TabGroupMoveAction]

    /// Returns nil when the menu should act on the clicked tab alone (see the
    /// file comment).
    ///
    /// - Parameters:
    ///   - windowTabs: Every tab in the window, in window order.
    ///   - selectedIndexes: Indexes into `windowTabs` of the selected tabs.
    ///   - clickedIndex: The index of the right-clicked tab.
    @objc init?(windowTabs: [TabMoveCandidate],
                selectedIndexes: [Int],
                clickedIndex: Int) {
        let selected = Set(selectedIndexes.filter { windowTabs.indices.contains($0) })
        guard selected.count >= 2, selected.contains(clickedIndex) else {
            return nil
        }
        let ordered = selected.sorted()
        guard let last = ordered.last else {
            return nil
        }
        indexes = ordered
        otherIndexes = windowTabs.indices.filter { !selected.contains($0) && !windowTabs[$0].isPinned }

        let anyTmux = ordered.contains { windowTabs[$0].isTmux }
        canDuplicate = !anyTmux

        var insertion = last + 1
        if let group = windowTabs[last].topLevelGroupID {
            while insertion < windowTabs.count && windowTabs[insertion].isInGroup(group) {
                insertion += 1
            }
        }
        duplicateInsertionIndex = insertion
        copiesArePinned = windowTabs[last].isPinned

        let pinning = !windowTabs[clickedIndex].isPinned
        pins = pinning
        let changing = ordered.filter { windowTabs[$0].isPinned != pinning }
        pinOrder = pinning ? changing : changing.reversed()
        var changed = Set<Int>()
        for index in changing {
            guard let group = windowTabs[index].topLevelGroupID else {
                changed.insert(index)
                continue
            }
            let members = windowTabs.indices.filter { windowTabs[$0].isInGroup(group) }
            if members.contains(where: { windowTabs[$0].isTmux }) {
                continue
            }
            changed.formUnion(members.filter { windowTabs[$0].isPinned != pinning })
        }
        pinChangeCount = changed.count
        canTogglePinned = !anyTmux && pinChangeCount > 0

        groupActions = TabGroupMoveAction.actions(for: ordered, of: windowTabs)
        super.init()
    }

    /// What happens to the group of the tab at `position` in `indexes` in a
    /// saved arrangement.
    @objc(groupActionAtPosition:)
    func groupAction(at position: Int) -> TabGroupMoveAction {
        guard groupActions.indices.contains(position) else {
            return .notGrouped
        }
        return groupActions[position]
    }
}
