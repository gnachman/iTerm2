//
//  TabSelectionTargetsTests.swift
//  ModernTests
//
//  What a tab's context menu acts on when it was opened on one of several
//  selected tabs: which tabs, in what order, where copies go, which way
//  Pin goes, and what happens to groups in a saved arrangement.
//

import XCTest
@testable import iTerm2SharedARC

final class TabSelectionTargetsTests: XCTestCase {
    private func tab(_ group: String? = nil,
                     parent: String? = nil,
                     pinned: Bool = false,
                     tmux: Bool = false) -> TabMoveCandidate {
        return TabMoveCandidate(groupID: group, parentGroupID: parent, isPinned: pinned, isTmux: tmux)
    }

    private func targets(_ tabs: [TabMoveCandidate],
                         selected: [Int],
                         clicked: Int) -> TabSelectionTargets? {
        return TabSelectionTargets(windowTabs: tabs, selectedIndexes: selected, clickedIndex: clicked)
    }

    private func actions(_ targets: TabSelectionTargets) -> [TabGroupMoveAction] {
        return targets.indexes.indices.map { targets.groupAction(at: $0) }
    }

    // MARK: - When the menu acts on the selection

    func testSelectedTabsInWindowOrder() throws {
        let result = try XCTUnwrap(targets([tab(), tab(), tab(), tab(), tab()], selected: [3, 0, 2], clicked: 2))
        XCTAssertEqual(result.indexes, [0, 2, 3])
    }

    func testDuplicateAndOutOfRangeIndexesAreIgnored() throws {
        let result = try XCTUnwrap(targets([tab(), tab(), tab(), tab()], selected: [1, 1, 9, -1, 2], clicked: 1))
        XCTAssertEqual(result.indexes, [1, 2])
    }

    func testFewerThanTwoSelectedTabsActsOnTheClickedTabAlone() {
        XCTAssertNil(targets([tab(), tab(), tab()], selected: [1], clicked: 1))
        XCTAssertNil(targets([tab(), tab(), tab()], selected: [], clicked: 1))
        XCTAssertNil(targets([tab(), tab(), tab()], selected: [1, 7], clicked: 1))
    }

    func testTheTabOnShowDoesNotMatter() throws {
        // Close Other Tabs closes every unselected tab, whichever is on show.
        let result = try XCTUnwrap(targets([tab(), tab(), tab(), tab()], selected: [1, 3], clicked: 3))
        XCTAssertEqual(result.indexes, [1, 3])
        XCTAssertEqual(result.otherIndexes, [0, 2])
    }

    func testClickingAnUnselectedTabActsOnItAlone() {
        XCTAssertNil(targets([tab(), tab(), tab(), tab()], selected: [0, 1], clicked: 3))
    }

    func testEveryTabCanBeSelected() throws {
        // Unlike moving them to a new window, closing or duplicating every tab
        // means something.
        let result = try XCTUnwrap(targets([tab(), tab(), tab()], selected: [0, 1, 2], clicked: 0))
        XCTAssertEqual(result.indexes, [0, 1, 2])
        XCTAssertEqual(result.otherIndexes, [])
    }

    func testPinnedTabsCanBeSelected() throws {
        let result = try XCTUnwrap(targets([tab(pinned: true), tab(), tab()], selected: [0, 1], clicked: 1))
        XCTAssertEqual(result.indexes, [0, 1])
    }

    // MARK: - Close Other Tabs

    func testCloseOtherTabsClosesEveryUnselectedTab() throws {
        let result = try XCTUnwrap(targets([tab(), tab(), tab(), tab(), tab()], selected: [1, 3], clicked: 3))
        XCTAssertEqual(result.otherIndexes, [0, 2, 4])
    }

    func testCloseOtherTabsSparesPinnedTabs() throws {
        let tabs = [tab(pinned: true), tab(pinned: true), tab(), tab(), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [2, 3], clicked: 2))
        XCTAssertEqual(result.otherIndexes, [4])
    }

    // MARK: - Duplicate

    func testCopiesGoAfterTheLastSelectedTab() throws {
        let result = try XCTUnwrap(targets([tab(), tab(), tab(), tab(), tab()], selected: [0, 2], clicked: 0))
        XCTAssertTrue(result.canDuplicate)
        XCTAssertEqual(result.duplicateInsertionIndex, 3)
        XCTAssertFalse(result.copiesArePinned)
    }

    func testCopiesGoAtTheEndWhenTheLastTabIsSelected() throws {
        let result = try XCTUnwrap(targets([tab(), tab(), tab()], selected: [0, 2], clicked: 2))
        XCTAssertEqual(result.duplicateInsertionIndex, 3)
    }

    func testCopiesGoAfterTheGroupOfTheLastSelectedTab() throws {
        // The last selected tab is in the middle of group g, so the copies
        // would split it.
        let tabs = [tab(), tab("g"), tab("g"), tab("g"), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 2], clicked: 0))
        XCTAssertEqual(result.duplicateInsertionIndex, 4)
    }

    func testCopiesGoAfterTheWholeTopLevelGroup() throws {
        // p holds sub-group s, then more of p.
        let tabs = [tab(), tab("s", parent: "p"), tab("s", parent: "p"), tab("p"), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 1], clicked: 0))
        XCTAssertEqual(result.duplicateInsertionIndex, 4)
    }

    func testCopiesArePinnedOnlyWhenEverySelectedTabIs() throws {
        let tabs = [tab(pinned: true), tab(pinned: true), tab(pinned: true), tab()]
        let allPinned = try XCTUnwrap(targets(tabs, selected: [0, 1], clicked: 0))
        XCTAssertTrue(allPinned.copiesArePinned)
        XCTAssertEqual(allPinned.duplicateInsertionIndex, 2)
        // A pinned copy can't come after an unpinned tab.
        let mixed = try XCTUnwrap(targets(tabs, selected: [1, 3], clicked: 1))
        XCTAssertFalse(mixed.copiesArePinned)
        XCTAssertEqual(mixed.duplicateInsertionIndex, 4)
    }

    func testATmuxTabInTheSelectionPreventsDuplicatingAndPinning() throws {
        let result = try XCTUnwrap(targets([tab(), tab(tmux: true), tab()], selected: [0, 1], clicked: 0))
        XCTAssertFalse(result.canDuplicate)
        XCTAssertFalse(result.canTogglePinned)
        // Closing still works.
        XCTAssertEqual(result.indexes, [0, 1])
    }

    // MARK: - Pin and Unpin

    func testPinsWhenTheClickedTabIsUnpinned() throws {
        let tabs = [tab(pinned: true), tab(), tab(), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 1, 3], clicked: 1))
        XCTAssertTrue(result.pins)
        XCTAssertTrue(result.canTogglePinned)
        // Left to right, skipping the one already pinned.
        XCTAssertEqual(result.pinOrder, [1, 3])
        XCTAssertEqual(result.pinChangeCount, 2)
    }

    func testUnpinsWhenTheClickedTabIsPinned() throws {
        let tabs = [tab(pinned: true), tab(pinned: true), tab(pinned: true), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 2, 3], clicked: 2))
        XCTAssertFalse(result.pins)
        // Right to left, skipping the one already unpinned.
        XCTAssertEqual(result.pinOrder, [2, 0])
        XCTAssertEqual(result.pinChangeCount, 2)
    }

    func testPinCountsTheRestOfEachChangingTabsGroup() throws {
        let tabs = [tab(), tab("G"), tab("G"), tab("G"), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 1], clicked: 0))
        XCTAssertEqual(result.pinOrder, [0, 1])
        XCTAssertEqual(result.pinChangeCount, 4)
    }

    func testPinCountsAWholeTopLevelGroupForATabInASubgroup() throws {
        let tabs = [tab("P"), tab("S", parent: "P"), tab("S", parent: "P"), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [2, 3], clicked: 3))
        XCTAssertEqual(result.pinChangeCount, 4)
    }

    func testUnpinCountsTheRestOfEachChangingTabsGroup() throws {
        let tabs = [tab("G", pinned: true), tab("G", pinned: true), tab(pinned: true), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [1, 2], clicked: 2))
        XCTAssertFalse(result.pins)
        XCTAssertEqual(result.pinChangeCount, 3)
    }

    func testPinCountLeavesOutAGroupWithATmuxTab() throws {
        // Pin Tab leaves such a group as it is.
        let tabs = [tab(), tab("G"), tab("G", tmux: true), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 1], clicked: 0))
        XCTAssertTrue(result.canTogglePinned)
        XCTAssertEqual(result.pinChangeCount, 1)
    }

    func testNoPinWhenNoTabWouldChange() throws {
        let tabs = [tab(pinned: true), tab("G"), tab("G", tmux: true)]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 1], clicked: 1))
        XCTAssertTrue(result.pins)
        XCTAssertEqual(result.pinChangeCount, 0)
        XCTAssertFalse(result.canTogglePinned)
    }

    // MARK: - Groups in a saved arrangement

    func testWholeGroupKeepsItsMembership() throws {
        let tabs = [tab(), tab("g"), tab("g"), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 1, 2], clicked: 1))
        XCTAssertEqual(actions(result), [.notGrouped, .keepGroup, .keepGroup])
    }

    func testPartOfAGroupLeavesIt() throws {
        let tabs = [tab("g"), tab("g"), tab("g"), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [1, 2, 3], clicked: 3))
        XCTAssertEqual(actions(result), [.leaveGroup, .leaveGroup, .notGrouped])
    }

    func testWholeSubgroupWithoutItsParentLeavesTheParent() throws {
        let tabs = [tab("p"), tab("s", parent: "p"), tab("s", parent: "p"), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [1, 2], clicked: 1))
        XCTAssertEqual(actions(result), [.leaveParentGroup, .leaveParentGroup])
    }

    func testWholeParentGroupKeepsItsSubgroups() throws {
        let tabs = [tab("p"), tab("s", parent: "p"), tab("s", parent: "p"), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 1, 2], clicked: 0))
        XCTAssertEqual(actions(result), [.keepGroup, .keepGroup, .keepGroup])
    }

    func testPinnedGroupKeepsItsMembership() throws {
        // Pinned tabs don't change what happens to groups.
        let tabs = [tab("g", pinned: true), tab("g", pinned: true), tab()]
        let result = try XCTUnwrap(targets(tabs, selected: [0, 1], clicked: 0))
        XCTAssertEqual(actions(result), [.keepGroup, .keepGroup])
    }

    func testGroupActionOutOfRangeIsNone() throws {
        let result = try XCTUnwrap(targets([tab("g"), tab("g"), tab()], selected: [0, 1], clicked: 0))
        XCTAssertEqual(result.groupAction(at: 5), .notGrouped)
        XCTAssertEqual(result.groupAction(at: -1), .notGrouped)
    }
}
