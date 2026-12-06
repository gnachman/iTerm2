//
//  TabsToNewWindowPlan.swift
//  iTerm2SharedARC
//
//  Which tabs “Move N Tabs to New Window” moves, in what order, and what
//  happens to their groups. The window (PseudoTerminal) does the moving; this
//  decides it, so the rules can be tested without windows.
//
//  - The selected tabs move in window order. The active tab stays active in
//    the new window if it moves; otherwise the first moved tab is active
//    there, and this window keeps its active tab.
//  - A group whose tabs all move goes along intact, its sub-groups nested in it.
//  - A tab whose group only partly moves leaves the group (and the group's
//    parent). A group can't live in two windows.
//  - A sub-group that moves whole without its parent group becomes a
//    top-level group in the new window.
//  - Nothing moves when fewer than two tabs are selected, when every tab is
//    (the new window would be a copy of this one), or when a pinned tab is
//    (as Move to New Window refuses for one pinned tab).
//

import Foundation

/// What a window knows about one of its tabs, for planning a move.
@objc(iTermTabMoveCandidate)
final class TabMoveCandidate: NSObject {
    @objc let groupID: String?
    @objc let parentGroupID: String?
    @objc let isPinned: Bool
    @objc let isTmux: Bool

    @objc init(groupID: String?, parentGroupID: String?, isPinned: Bool, isTmux: Bool) {
        self.groupID = groupID
        self.parentGroupID = parentGroupID
        self.isPinned = isPinned
        self.isTmux = isTmux
    }

    func isInGroup(_ id: String) -> Bool {
        return groupID == id || parentGroupID == id
    }

    /// The top-level group the tab is in, if any.
    var topLevelGroupID: String? {
        if let parentGroupID, !parentGroupID.isEmpty {
            return parentGroupID
        }
        if let groupID, !groupID.isEmpty {
            return groupID
        }
        return nil
    }
}

@objc(iTermTabGroupMoveAction)
enum TabGroupMoveAction: Int {
    /// The tab isn't in a group.
    case notGrouped
    /// The tab's group (and its parent group, if any) moves whole; keep it.
    case keepGroup
    /// The tab's sub-group moves whole but its parent group doesn't: keep the
    /// sub-group and make it top-level.
    case leaveParentGroup
    /// Only part of the tab's group moves: the tab leaves it.
    case leaveGroup

    /// What happens to the group of each of `ordered` (indexes into
    /// `windowTabs`) when those tabs go somewhere together without the rest:
    /// a group goes along only if all of its tabs do.
    static func actions(for ordered: [Int], of windowTabs: [TabMoveCandidate]) -> [TabGroupMoveAction] {
        let selected = Set(ordered)
        func goesWhole(_ groupID: String) -> Bool {
            return windowTabs.indices.allSatisfy { i in
                !windowTabs[i].isInGroup(groupID) || selected.contains(i)
            }
        }
        return ordered.map { i in
            let tab = windowTabs[i]
            guard let groupID = tab.groupID, !groupID.isEmpty else {
                return .notGrouped
            }
            guard goesWhole(groupID) else {
                return .leaveGroup
            }
            if let parentID = tab.parentGroupID, !parentID.isEmpty, !goesWhole(parentID) {
                return .leaveParentGroup
            }
            return .keepGroup
        }
    }
}

@objc(iTermTabsToNewWindowPlan)
final class TabsToNewWindowPlan: NSObject {
    /// The window indexes of the tabs to move, in window order.
    @objc let indexes: [Int]
    /// The position in `indexes` of the tab to make active in the new window.
    @objc let activePosition: Int
    private let groupActions: [TabGroupMoveAction]

    /// Returns nil when nothing should move (see the file comment).
    ///
    /// - Parameters:
    ///   - windowTabs: Every tab in the window, in window order.
    ///   - selectedIndexes: Indexes into `windowTabs` of the tabs to move.
    ///   - activeIndex: The index of the window's active tab.
    @objc init?(windowTabs: [TabMoveCandidate],
                selectedIndexes: [Int],
                activeIndex: Int) {
        let selected = Set(selectedIndexes.filter { windowTabs.indices.contains($0) })
        guard selected.count >= 2,
              selected.count < windowTabs.count,
              !selected.contains(where: { windowTabs[$0].isPinned }) else {
            return nil
        }
        let ordered = selected.sorted()
        indexes = ordered
        activePosition = ordered.firstIndex(of: activeIndex) ?? 0
        groupActions = TabGroupMoveAction.actions(for: ordered, of: windowTabs)
        super.init()
    }

    /// What happens to the group of the tab at `position` in `indexes`.
    @objc(groupActionAtPosition:)
    func groupAction(at position: Int) -> TabGroupMoveAction {
        guard groupActions.indices.contains(position) else {
            return .notGrouped
        }
        return groupActions[position]
    }
}
