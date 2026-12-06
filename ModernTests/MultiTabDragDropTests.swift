//
//  MultiTabDragDropTests.swift
//  ModernTests
//
//  Several selected tabs dragged together end up next to each other where they
//  are dropped: in the same tab bar, in another window's, or in a new window
//  when dropped outside every bar. A tab keeps its group only if the whole
//  group moves. These tests drive real terminal windows through the tab bar
//  delegate methods the drag calls when it drops (the drag itself is covered
//  by PSMTabSelectionDragTests).
//

import XCTest
@testable import iTerm2SharedARC

final class MultiTabDragDropTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?
    private var otherFixture: TerminalWindowTestFixture?
    private var newWindows: [PseudoTerminal] = []
    private var savedTabPosition: Int32?

    override func setUp() {
        super.setUp()
        fixture = makeFixture()
    }

    override func tearDown() {
        for terminal in newWindows {
            if let window = terminal.window {
                TerminalWindowTestFixture.noteClosedWindow(window)
                window.close()
            }
        }
        newWindows = []
        otherFixture?.close()
        otherFixture = nil
        fixture?.close()
        fixture = nil
        if let savedTabPosition {
            iTermPreferences.setInt(savedTabPosition, forKey: kPreferenceKeyTabPosition)
            self.savedTabPosition = nil
        }
        super.tearDown()
    }

    private func makeFixture() -> TerminalWindowTestFixture {
        let fixture = TerminalWindowTestFixture()
        // Four tabs in all: more don't fit in the fixture's window, and a tab
        // in the overflow menu can't be selected.
        for _ in 0..<3 {
            fixture.addTab()
        }
        return fixture
    }

    /// A vertical bar has room for the search field.
    private func useVerticalTabBar() {
        fixture?.close()
        savedTabPosition = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        iTermPreferences.setInt(2 /* PSMTab_LeftTab */, forKey: kPreferenceKeyTabPosition)
        fixture = makeFixture()
    }

        private func terminal() throws -> PseudoTerminal {
        return try XCTUnwrap(fixture?.terminal)
    }

    private func tabs() throws -> [PTYTab] {
        return try terminal().tabs() ?? []
    }

    private func tabBar() throws -> PSMTabBarControl {
        return try XCTUnwrap(terminal().tabBarControl())
    }

    private func items(_ tabs: [PTYTab]) throws -> [NSTabViewItem] {
        return try tabs.map { try XCTUnwrap($0.tabViewItem) }
    }

    /// Show `tabs[active]` and select `tabs[selected]`, as the drag would have
    /// found them.
    private func select(_ selected: [Int], showing active: Int) throws {
        let all = try tabs()
        try terminal().tabView().selectTabViewItem(try XCTUnwrap(all[active].tabViewItem))
        try tabBar().multiSelectedTabViewItemsForTesting = try items(selected.map { all[$0] })
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, selected.count, "precondition")
    }

    /// What the tab bar tells its delegate when the dragged `tabs` are dropped
    /// in `bar` before `anchor`.
    private func drop(_ tabs: [PTYTab],
                      in bar: PSMTabBarControl,
                      before anchor: PTYTab?,
                      joining groupID: String? = nil) throws {
        try terminal().tabView(try terminal().tabView(),
                               dropTabViewItems: try items(tabs),
                               inTabBar: bar,
                               beforeTabViewItem: anchor?.tabViewItem,
                               joiningGroupWithID: groupID)
    }

    private func group(_ tabs: [PTYTab], id: String) throws {
        for tab in tabs {
            try terminal().addTab(tab,
                                  toTabGroupWithID: id,
                                  name: id,
                                  color: .systemBlue,
                                  collapsed: false,
                                  parentGroupID: nil,
                                  parentName: nil,
                                  parentColor: nil,
                                  parentCollapsed: false,
                                  deferringExpansion: false)
        }
    }

    // MARK: - Starting

    /// Whether the tab bar may drag `tabs` together.
    private func mayDragTogether(_ tabs: [PTYTab]) throws -> Bool {
        return try terminal().tabView(try terminal().tabView(),
                                      shouldDragTabViewItems: try items(tabs),
                                      fromTabBar: try tabBar())
    }

    func testSelectedTabsMayBeDraggedTogether() throws {
        let all = try tabs()
        XCTAssertTrue(try mayDragTogether([all[1], all[3]]))
    }

    func testASelectionWithAPinnedTabIsNotDraggedTogether() throws {
        let all = try tabs()
        all[0].isPinned = true
        try terminal().tabsDidReorder()
        XCTAssertFalse(try mayDragTogether([all[0], all[2]]))
    }

    func testASelectionIsNotDraggedTogetherWithTheLayoutLocked() throws {
        let all = try tabs()
        _ = try terminal().perform(NSSelectorFromString("toggleLayoutLocked:"), with: nil)
        defer { _ = try? terminal().perform(NSSelectorFromString("toggleLayoutLocked:"), with: nil) }
        XCTAssertTrue(try terminal().layoutLocked, "precondition")
        XCTAssertFalse(try mayDragTogether([all[1], all[3]]))
    }

    func testASelectionIsNotDraggedTogetherDuringATabBarSearch() throws {
        // The drop handlers can't move it then, so the pressed tab goes alone.
        useVerticalTabBar()
        let all = try tabs()
        for (i, tab) in all.enumerated() {
            tab.titleOverride = "alpha \(i)"
        }
        let titled = expectation(for: NSPredicate { _, _ in
            all.allSatisfy { $0.tabViewItem?.label.contains("alpha") == true }
        }, evaluatedWith: nil)
        wait(for: [titled], timeout: 5)
        // Every tab matches, so the search hides none of them.
        let accessory = try XCTUnwrap(try tabBar().topAccessoryView)
        let field = try XCTUnwrap(accessory.subviews.compactMap { $0 as? NSSearchField }.first)
        field.stringValue = "alpha"
        field.sendAction(field.action, to: field.target)
        XCTAssertTrue(try terminal().isSearchingTabBar(), "precondition")
        XCTAssertFalse(try mayDragTogether([all[1], all[3]]))
    }

    // MARK: - The same tab bar

    func testDroppingInTheSameBarPutsTheTabsTogetherBeforeTheAnchor() throws {
        let all = try tabs()
        try select([0, 2], showing: 1)
        try drop([all[0], all[2]], in: try tabBar(), before: all[3])

        XCTAssertTrue(try tabs().elementsEqual([all[1], all[0], all[2], all[3]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[1], "the tab on show stays on show")
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, 0)
    }

    func testDroppingAtTheEndOfTheSameBar() throws {
        let all = try tabs()
        try select([0, 1], showing: 0)
        try drop([all[0], all[1]], in: try tabBar(), before: nil)

        XCTAssertTrue(try tabs().elementsEqual([all[2], all[3], all[0], all[1]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[0])
    }

    func testTheTabBarFollowsTheNewOrder() throws {
        let all = try tabs()
        try select([0, 2], showing: 1)
        try drop([all[0], all[2]], in: try tabBar(), before: nil)

        let barItems = try tabBar().cells().compactMap { ($0 as? PSMTabBarCell)?.representedObject as? NSTabViewItem }
        XCTAssertTrue(barItems.elementsEqual(try items([all[1], all[3], all[0], all[2]]), by: ===))
    }

    func testPartOfAGroupLeavesTheGroup() throws {
        let all = try tabs()
        try group([all[0], all[1]], id: "G")
        try select([1, 3], showing: 3)
        try drop([all[1], all[3]], in: try tabBar(), before: nil)

        XCTAssertNil(all[1].tabGroupID)
        XCTAssertEqual(all[0].tabGroupID, "G")
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[2], all[1], all[3]], by: ===))
    }

    func testAWholeGroupKeepsItsGroup() throws {
        let all = try tabs()
        try group([all[1], all[2]], id: "G")
        try select([1, 2, 3], showing: 3)
        try drop([all[1], all[2], all[3]], in: try tabBar(), before: all[0])

        XCTAssertEqual(all[1].tabGroupID, "G")
        XCTAssertEqual(all[2].tabGroupID, "G")
        XCTAssertNil(all[3].tabGroupID)
        XCTAssertTrue(try tabs().elementsEqual([all[1], all[2], all[3], all[0]], by: ===))
    }

    func testAPinnedTabIsNeverMoved() throws {
        let all = try tabs()
        all[2].isPinned = true
        try terminal().tabsDidReorder()
        let before = try tabs()
        try drop([all[2], all[3]], in: try tabBar(), before: nil)

        XCTAssertTrue(try tabs().elementsEqual(before, by: ===))
    }

    func testDroppingInsideAGroupJoinsIt() throws {
        let all = try tabs()
        try group([all[0], all[1]], id: "G")
        try select([2, 3], showing: 3)
        try drop([all[2], all[3]], in: try tabBar(), before: all[1], joining: "G")

        let order = try tabs().map { tab in all.firstIndex { $0 === tab } ?? -1 }
        XCTAssertEqual(order, [0, 2, 3, 1])
        XCTAssertEqual(all.map { $0.tabGroupID }, ["G", "G", "G", "G"])
        XCTAssertEqual(all[2].tabGroupName, "G", "joined tabs take the group’s name")
    }

    func testTabsFromAnotherGroupJoinTheGroupTheyAreDroppedIn() throws {
        let all = try tabs()
        try group([all[0], all[1]], id: "G")
        try group([all[2], all[3]], id: "H")
        try select([1, 3], showing: 0)
        try drop([all[1], all[3]], in: try tabBar(), before: all[2], joining: "H")

        XCTAssertEqual(all[0].tabGroupID, "G")
        XCTAssertEqual(all[1].tabGroupID, "H")
        XCTAssertEqual(all[3].tabGroupID, "H")
        XCTAssertEqual(all[1].tabGroupName, "H")
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[1], all[3], all[2]], by: ===))
    }

    // MARK: - Another window

    func testDroppingBetweenTabsOfAGroupInAnotherWindowJoinsItThere() throws {
        let all = try tabs()
        let other = TerminalWindowTestFixture()
        otherFixture = other
        other.addTab()
        let otherTabs = other.terminal.tabs() ?? []
        XCTAssertEqual(otherTabs.count, 2, "precondition")
        for tab in otherTabs {
            other.terminal.addTab(tab,
                                  toTabGroupWithID: "X",
                                  name: "X",
                                  color: .systemRed,
                                  collapsed: false,
                                  parentGroupID: nil,
                                  parentName: nil,
                                  parentColor: nil,
                                  parentCollapsed: false,
                                  deferringExpansion: false)
        }
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        try select([1, 3], showing: 0)
        try drop([all[1], all[3]], in: otherBar, before: otherTabs[1], joining: "X")

        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual([otherTabs[0], all[1], all[3], otherTabs[1]], by: ===))
        XCTAssertEqual((other.terminal.tabs() ?? []).map { $0.tabGroupID }, ["X", "X", "X", "X"])
    }

    func testDroppingInsideAGroupInAnotherWindowJoinsIt() throws {
        let all = try tabs()
        let other = TerminalWindowTestFixture()
        otherFixture = other
        let otherTab = try XCTUnwrap(other.terminal.tabs()?.first)
        other.terminal.addTab(otherTab,
                              toTabGroupWithID: "X",
                              name: "X",
                              color: .systemRed,
                              collapsed: false,
                              parentGroupID: nil,
                              parentName: nil,
                              parentColor: nil,
                              parentCollapsed: false,
                              deferringExpansion: false)
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        try select([1, 3], showing: 0)
        try drop([all[1], all[3]], in: otherBar, before: nil, joining: "X")

        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual([otherTab, all[1], all[3]], by: ===))
        XCTAssertEqual(all[1].tabGroupID, "X")
        XCTAssertEqual(all[3].tabGroupID, "X")
        XCTAssertEqual(all[3].tabGroupName, "X")
    }

    func testDroppingInAnotherWindowMovesTheTabsThereTogether() throws {
        let all = try tabs()
        let other = TerminalWindowTestFixture()
        otherFixture = other
        let otherTab = try XCTUnwrap(other.terminal.tabs()?.first)
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        try select([1, 3], showing: 3)
        try drop([all[1], all[3]], in: otherBar, before: otherTab)

        let destTabs = other.terminal.tabs() ?? []
        XCTAssertTrue(destTabs.elementsEqual([all[1], all[3], otherTab], by: ===))
        XCTAssertTrue(other.terminal.currentTab() === all[3], "the tab on show moved, so it is on show there")
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[2]], by: ===))
    }

    func testDroppingInAnotherWindowShowsTheFirstMovedTabIfTheTabOnShowStays() throws {
        let all = try tabs()
        let other = TerminalWindowTestFixture()
        otherFixture = other
        let otherTab = try XCTUnwrap(other.terminal.tabs()?.first)
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        try select([1, 3], showing: 0)
        try drop([all[1], all[3]], in: otherBar, before: nil)

        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual([otherTab, all[1], all[3]], by: ===))
        XCTAssertTrue(other.terminal.currentTab() === all[1])
        XCTAssertTrue(try terminal().currentTab() === all[0])
    }

    func testAGroupLeftBehindInPartStaysInThisWindow() throws {
        let all = try tabs()
        try group([all[0], all[1]], id: "G")
        let other = TerminalWindowTestFixture()
        otherFixture = other
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        try select([1, 2], showing: 2)
        try drop([all[1], all[2]], in: otherBar, before: nil)

        XCTAssertNil(all[1].tabGroupID)
        XCTAssertEqual(all[0].tabGroupID, "G")
        XCTAssertEqual(other.terminal.tabs(inGroup: "G").count, 0)
    }

    // MARK: - A new window

    func testDroppingOutsideEveryBarMovesTheTabsToANewWindowThere() throws {
        let all = try tabs()
        try select([1, 3], showing: 3)
        // Somewhere on the same screen as this window, so it isn't moved to fit.
        let sourceFrame = try XCTUnwrap(fixture?.window.frame)
        let topLeft = NSPoint(x: sourceFrame.minX + 40, y: sourceFrame.maxY - 40)
        try terminal().tabView(try terminal().tabView(),
                               tearOffTabViewItems: try items([all[1], all[3]]),
                               atScreenPoint: topLeft)

        let dest = try XCTUnwrap(all[1].realParentWindow() as? PseudoTerminal)
        XCTAssertFalse(dest === (try terminal()), "The tabs did not move")
        if !(dest === (try terminal())) {
            newWindows.append(dest)
        }
        XCTAssertTrue((dest.tabs() ?? []).elementsEqual([all[1], all[3]], by: ===))
        XCTAssertTrue(dest.currentTab() === all[3])
        let frame = try XCTUnwrap(dest.window?.frame)
        XCTAssertEqual(frame.minX, topLeft.x, accuracy: 1)
        XCTAssertEqual(frame.maxY, topLeft.y, accuracy: 1)
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[2]], by: ===))
    }
}
