//
//  SelectMostRecentTabAfterCloseTests.swift
//  ModernTests
//
//  The advanced setting that selects the most recently used tab, not a
//  neighbor, when the selected tab closes.
//

import XCTest
@testable import iTerm2SharedARC

final class SelectMostRecentTabAfterCloseTests: XCTestCase {
    private var savedSetting = false
    private var fixture: TerminalWindowTestFixture!

    override func setUp() {
        super.setUp()
        savedSetting = iTermAdvancedSettingsModel.selectMostRecentTabAfterClosingTab()
        fixture = TerminalWindowTestFixture()
    }

    override func tearDown() {
        fixture.close()
        fixture = nil
        iTermAdvancedSettingsModel.setSelectMostRecentTabAfterClosingTab(savedSetting)
        super.tearDown()
    }

    private func makeTabs(_ count: Int) throws -> [PTYTab] {
        for _ in 1..<count {
            _ = fixture.addTab()
        }
        let tabs = try XCTUnwrap(fixture.terminal.tabs())
        XCTAssertEqual(tabs.count, count, "precondition")
        return tabs
    }

    private func select(_ tab: PTYTab) {
        fixture.terminal.tabView().selectTabViewItem(tab.tabViewItem)
    }

    private func selectedIndex(in tabs: [PTYTab]) -> Int? {
        return tabs.firstIndex { $0 === fixture.terminal.currentTab() }
    }

    /// Opens a tab at the end while the first of three is selected, and
    /// closes it right away.
    private func openAndCloseATab(from tabs: [PTYTab]) throws {
        select(tabs[0])
        _ = fixture.addTab()
        let added = try XCTUnwrap(fixture.terminal.tabs()?.last)
        XCTAssertFalse(tabs.contains { $0 === added }, "precondition: a new tab goes last")
        XCTAssertTrue(fixture.terminal.currentTab() === added, "precondition: a new tab is selected")
        fixture.terminal.close(added)
    }

    func testClosingANewTabReturnsToTheTabItWasOpenedFrom() throws {
        iTermAdvancedSettingsModel.setSelectMostRecentTabAfterClosingTab(true)
        let tabs = try makeTabs(3)
        try openAndCloseATab(from: tabs)
        XCTAssertEqual(selectedIndex(in: tabs), 0)
    }

    func testClosingANewTabSelectsItsNeighborWhenTheSettingIsOff() throws {
        iTermAdvancedSettingsModel.setSelectMostRecentTabAfterClosingTab(false)
        let tabs = try makeTabs(3)
        try openAndCloseATab(from: tabs)
        XCTAssertEqual(selectedIndex(in: tabs), 2)
    }

    func testClosingTabsWalksBackThroughTheOrderTheyWereUsedIn() throws {
        iTermAdvancedSettingsModel.setSelectMostRecentTabAfterClosingTab(true)
        let tabs = try makeTabs(4)
        select(tabs[3])
        select(tabs[0])
        select(tabs[2])
        fixture.terminal.close(tabs[2])
        XCTAssertEqual(selectedIndex(in: tabs), 0)
        fixture.terminal.close(tabs[0])
        XCTAssertEqual(selectedIndex(in: tabs), 3)
    }

    func testClosingAnUnselectedTabKeepsTheSelection() throws {
        iTermAdvancedSettingsModel.setSelectMostRecentTabAfterClosingTab(true)
        let tabs = try makeTabs(3)
        select(tabs[2])
        select(tabs[1])
        fixture.terminal.close(tabs[2])
        XCTAssertEqual(selectedIndex(in: tabs), 1)
    }

    /// Moving the selected tab to a new window removes it too.
    func testMovingSelectedTabsAwayShowsTheMostRecentlyUsedTabThatStays() throws {
        iTermAdvancedSettingsModel.setSelectMostRecentTabAfterClosingTab(true)
        let tabs = try makeTabs(4)
        select(tabs[0])
        select(tabs[3])
        select(tabs[2])
        fixture.terminal.moveTabsToNewWindow([tabs[2], tabs[3]])
        let dest = try XCTUnwrap(tabs[2].realParentWindow() as? PseudoTerminal)
        defer {
            if let window = dest.window {
                TerminalWindowTestFixture.noteClosedWindow(window)
                window.close()
            }
        }
        XCTAssertFalse(dest === fixture.terminal, "The tabs did not move")
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[0])
    }
}
