//
//  TabsToNewWindowPlanTests.swift
//  iTerm2XCTests
//
//  “Move N Tabs to New Window” moves the selected tabs, in window order, into
//  one new window. A tab keeps its group only if the whole group moves with it;
//  a sub-group that moves without its parent group becomes a top-level group.
//  These tests exercise the plan alone, without windows.
//

import XCTest
@testable import iTerm2SharedARC

final class TabsToNewWindowPlanTests: XCTestCase {
    private func tab(_ group: String? = nil,
                     parent: String? = nil,
                     pinned: Bool = false) -> TabMoveCandidate {
        return TabMoveCandidate(groupID: group, parentGroupID: parent, isPinned: pinned, isTmux: false)
    }

    private func plan(_ tabs: [TabMoveCandidate],
                      selected: [Int],
                      active: Int) -> TabsToNewWindowPlan? {
        return TabsToNewWindowPlan(windowTabs: tabs, selectedIndexes: selected, activeIndex: active)
    }

    private func actions(_ plan: TabsToNewWindowPlan) -> [TabGroupMoveAction] {
        return plan.indexes.indices.map { plan.groupAction(at: $0) }
    }

    // MARK: - Which tabs, in what order

    func testMovesSelectedTabsInWindowOrder() throws {
        let result = try XCTUnwrap(plan([tab(), tab(), tab(), tab(), tab()], selected: [3, 0, 2], active: 2))
        XCTAssertEqual(result.indexes, [0, 2, 3])
        XCTAssertEqual(actions(result), [.notGrouped, .notGrouped, .notGrouped])
    }

    func testTheActiveSelectedTabStaysActive() throws {
        let result = try XCTUnwrap(plan([tab(), tab(), tab(), tab()], selected: [1, 2, 3], active: 2))
        XCTAssertEqual(result.activePosition, 1)
    }

    func testActiveTabOutsideTheSelectionFallsBackToTheFirst() throws {
        let result = try XCTUnwrap(plan([tab(), tab(), tab(), tab()], selected: [2, 3], active: 0))
        XCTAssertEqual(result.activePosition, 0)
    }

    func testActiveTabBetweenSelectedTabsStaysBehind() throws {
        let result = try XCTUnwrap(plan([tab(), tab(), tab(), tab()], selected: [1, 3], active: 2))
        XCTAssertEqual(result.indexes, [1, 3])
        XCTAssertEqual(result.activePosition, 0)
    }

    func testDuplicateAndOutOfRangeIndexesAreIgnored() throws {
        let result = try XCTUnwrap(plan([tab(), tab(), tab(), tab()], selected: [1, 1, 9, -1, 2], active: 1))
        XCTAssertEqual(result.indexes, [1, 2])
    }

    // MARK: - When there is nothing to do

    func testFewerThanTwoTabsIsNotAPlan() {
        XCTAssertNil(plan([tab(), tab(), tab()], selected: [1], active: 1))
        XCTAssertNil(plan([tab(), tab(), tab()], selected: [], active: 1))
    }

    func testSelectingEveryTabIsNotAPlan() {
        // The new window would hold exactly what this one does.
        XCTAssertNil(plan([tab(), tab(), tab()], selected: [0, 1, 2], active: 0))
    }

    func testAPinnedTabInTheSelectionIsNotAPlan() {
        // As with Move to New Window for one tab, pinned tabs stay put.
        XCTAssertNil(plan([tab(pinned: true), tab(), tab(), tab()], selected: [0, 1, 2], active: 1))
    }

    // MARK: - Groups

    func testWholeGroupKeepsItsMembership() throws {
        let tabs = [tab(), tab("g"), tab("g"), tab()]
        let result = try XCTUnwrap(plan(tabs, selected: [1, 2], active: 1))
        XCTAssertEqual(actions(result), [.keepGroup, .keepGroup])
    }

    func testPartOfAGroupLeavesIt() throws {
        let tabs = [tab("g"), tab("g"), tab("g"), tab()]
        let result = try XCTUnwrap(plan(tabs, selected: [1, 2, 3], active: 1))
        XCTAssertEqual(actions(result), [.leaveGroup, .leaveGroup, .notGrouped])
    }

    func testMixOfWholeAndPartialGroups() throws {
        let tabs = [tab("a"), tab("a"), tab("b"), tab("b"), tab()]
        let result = try XCTUnwrap(plan(tabs, selected: [0, 1, 3], active: 3))
        XCTAssertEqual(result.indexes, [0, 1, 3])
        XCTAssertEqual(actions(result), [.keepGroup, .keepGroup, .leaveGroup])
    }

    func testWholeParentGroupKeepsItsSubgroupsNested() throws {
        // Group p holds one tab directly and sub-group s with two.
        let tabs = [tab("p"), tab("s", parent: "p"), tab("s", parent: "p"), tab()]
        let result = try XCTUnwrap(plan(tabs, selected: [0, 1, 2], active: 0))
        XCTAssertEqual(actions(result), [.keepGroup, .keepGroup, .keepGroup])
    }

    func testWholeSubgroupWithoutItsParentLeavesTheParent() throws {
        let tabs = [tab("p"), tab("s", parent: "p"), tab("s", parent: "p"), tab()]
        let result = try XCTUnwrap(plan(tabs, selected: [1, 2], active: 1))
        XCTAssertEqual(actions(result), [.leaveParentGroup, .leaveParentGroup])
    }

    func testPartOfASubgroupLeavesBothGroups() throws {
        let tabs = [tab("p"), tab("s", parent: "p"), tab("s", parent: "p"), tab()]
        let result = try XCTUnwrap(plan(tabs, selected: [0, 1], active: 0))
        // Tab 0 is in p, but p's other members (the rest of s) stay behind.
        XCTAssertEqual(actions(result), [.leaveGroup, .leaveGroup])
    }

    func testParentGroupWithNoDirectMembersMovesWhole() throws {
        // Every tab of p is in one of its sub-groups.
        let tabs = [tab("s1", parent: "p"), tab("s2", parent: "p"), tab()]
        let result = try XCTUnwrap(plan(tabs, selected: [0, 1], active: 0))
        XCTAssertEqual(actions(result), [.keepGroup, .keepGroup])
    }

    func testGroupActionOutOfRangeIsNone() throws {
        let result = try XCTUnwrap(plan([tab("g"), tab("g"), tab()], selected: [0, 1], active: 0))
        XCTAssertEqual(result.groupAction(at: 5), .notGrouped)
        XCTAssertEqual(result.groupAction(at: -1), .notGrouped)
    }
}
