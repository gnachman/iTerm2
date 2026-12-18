//
//  MultiTabMoveToNewWindowTests.swift
//  ModernTests
//
//  After selecting several tabs by Shift-clicking, the context menu of
//  one of them offers “Move N Tabs to New Window”, and so does the Window menu.
//  It moves the selected tabs, in order, into one new window, which becomes key
//  with the same tab active. Tabs leave a group unless the whole group moves.
//  These tests drive a real terminal window and the real tab bar.
//

import XCTest
@testable import iTerm2SharedARC

final class MultiTabMoveToNewWindowTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?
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

    // Only a vertical tab bar has a search field.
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

    // A complete click (down and up) in the middle of `tab`'s cell.
    private func click(_ tab: PTYTab, modifiers: NSEvent.ModifierFlags = []) throws {
        let bar = try tabBar()
        bar.updateWithoutAnimation()
        let cells = bar.cells().compactMap { $0 as? PSMTabBarCell }
        let cell = try XCTUnwrap(cells.first {
            ($0.representedObject as? NSTabViewItem) === tab.tabViewItem && !$0.isTabGroupChip
        })
        XCTAssertFalse(cell.frame.isEmpty, "The tab to click has no frame")
        let window = try XCTUnwrap(fixture?.window)
        let location = bar.convert(NSPoint(x: cell.frame.midX, y: cell.frame.midY), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            return try XCTUnwrap(NSEvent.mouseEvent(with: type,
                                                    location: location,
                                                    modifierFlags: modifiers,
                                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: window.windowNumber,
                                                    context: nil,
                                                    eventNumber: 0,
                                                    clickCount: 1,
                                                    pressure: 1))
        }
        bar.mouseDown(with: try event(.leftMouseDown))
        bar.mouseUp(with: try event(.leftMouseUp))
    }

    // Select `tabs[first]` through `tabs[last]` the way a user does: click the
    // first, then Shift-click the last.
    private func select(_ first: Int, through last: Int) throws {
        let all = try tabs()
        try click(all[first])
        try click(all[last], modifiers: .shift)
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, abs(last - first) + 1)
    }

    // Select `tabs[active]` through `tabs[other]` with `tabs[active]` as the
    // active tab. Whether a Shift-click switches to the clicked tab isn't what
    // these tests are about, so if Shift-clicking `other` switched to it, select
    // the range from the other end instead.
    private func select(keepingActive active: Int, through other: Int) throws {
        let all = try tabs()
        try select(active, through: other)
        if try terminal().currentTab() !== all[active] {
            try select(other, through: active)
        }
        XCTAssertTrue(try terminal().currentTab() === all[active], "precondition")
    }

    // Make `tabs[selected]` the selection while `tabs[active]` stays on show,
    // whether or not it is one of them. Not every build can click such a
    // selection, so this sets the tab bar's selection directly.
    private func select(_ selected: [Int], showing active: Int) throws {
        let all = try tabs()
        try click(all[active])
        let bar = try tabBar()
        bar.multiSelectedTabViewItemsForTesting = try selected.map { try XCTUnwrap(all[$0].tabViewItem) }
        XCTAssertEqual(bar.multiSelectedTabViewItems.count, selected.count, "precondition")
        XCTAssertTrue(try terminal().currentTab() === all[active], "precondition")
    }

    private func contextMenu(for tab: PTYTab) throws -> NSMenu {
        let item = try XCTUnwrap(tab.tabViewItem)
        let tabView = try XCTUnwrap(item.tabView)
        return try XCTUnwrap(terminal().tabView(tabView, menuFor: item))
    }

    private let moveSelected = NSSelectorFromString("moveSelectedTabsToNewWindow:")
    private let moveOne = NSSelectorFromString("moveTabToNewWindowContextualMenuAction:")

    private func items(in menu: NSMenu, action: Selector) -> [NSMenuItem] {
        return menu.items.filter { $0.action == action }
    }

    // Neither PseudoTerminal nor iTermApplicationDelegate declares
    // NSMenuItemValidation to Swift, so look the method up dynamically.
    private func validate(_ item: NSMenuItem, with validator: AnyObject) throws -> Bool {
        return try XCTUnwrap(validator.validateMenuItem?(item))
    }

    private func validate(_ item: NSMenuItem) throws -> Bool {
        return try validate(item, with: terminal())
    }

    private func windowMenuItem() -> NSMenuItem {
        return NSMenuItem(title: PseudoTerminal.titleForMovingSelectedTabsToNewWindow(),
                          action: moveSelected,
                          keyEquivalent: "")
    }

    // The Window menu's item is disabled with its plain title, and a context
    // menu offers to move only the clicked tab.
    private func assertCannotMoveSelection(_ selected: [Int], file: StaticString = #filePath, line: UInt = #line) throws {
        let item = windowMenuItem()
        XCTAssertFalse(try validate(item), file: file, line: line)
        XCTAssertEqual(item.title, PseudoTerminal.titleForMovingSelectedTabsToNewWindow(), file: file, line: line)
        // A selected tab's menu shows the move, disabled, instead of offering
        // to move that tab alone.
        let all = try tabs()
        for i in selected {
            let menu = try contextMenu(for: all[i])
            let moveItems = items(in: menu, action: moveSelected)
            XCTAssertEqual(moveItems.count, 1, "tab \(i)", file: file, line: line)
            for moveItem in moveItems {
                XCTAssertFalse(try validate(moveItem), "tab \(i)", file: file, line: line)
                XCTAssertTrue(moveItem.title.contains("\(selected.count)"), "tab \(i): \(moveItem.title)", file: file, line: line)
            }
            XCTAssertEqual(items(in: menu, action: moveOne).count, 0, "tab \(i)", file: file, line: line)
        }
    }

    private func group(_ tabs: [PTYTab], id: String, parent: String? = nil) throws {
        for tab in tabs {
            try terminal().addTab(tab,
                                  toTabGroupWithID: id,
                                  name: id,
                                  color: .systemBlue,
                                  collapsed: false,
                                  parentGroupID: parent,
                                  parentName: parent,
                                  parentColor: parent == nil ? nil : .systemGreen,
                                  parentCollapsed: false,
                                  deferringExpansion: false)
        }
    }

    // Choose the context menu's Move N Tabs item and return the new window.
    private func moveSelection(rightClicking tab: PTYTab) throws -> PseudoTerminal {
        let item = try XCTUnwrap(items(in: try contextMenu(for: tab), action: moveSelected).first)
        _ = try terminal().perform(moveSelected, with: item)
        let dest = try XCTUnwrap(tab.realParentWindow() as? PseudoTerminal)
        XCTAssertFalse(dest === (try terminal()), "The tab did not move")
        if !(dest === (try terminal())) {
            newWindows.append(dest)
        }
        return dest
    }

    // MARK: - The menu

    func testContextMenuOnASelectedTabOffersToMoveTheSelection() throws {
        try select(1, through: 3)
        let menu = try contextMenu(for: try tabs()[2])
        let moveItems = items(in: menu, action: moveSelected)
        XCTAssertEqual(moveItems.count, 1)
        XCTAssertEqual(items(in: menu, action: moveOne).count, 0)
        XCTAssertEqual((moveItems.first?.representedObject as? [NSTabViewItem])?.count, 3)
        XCTAssertTrue(moveItems.first?.title.contains("3") ?? false, moveItems.first?.title ?? "no title")
    }

    func testContextMenuOnAnUnselectedTabMovesOnlyThatTab() throws {
        try select(1, through: 2)
        let menu = try contextMenu(for: try tabs()[3])
        XCTAssertEqual(items(in: menu, action: moveSelected).count, 0)
        XCTAssertEqual(items(in: menu, action: moveOne).count, 1)
    }

    func testWindowMenuItemIsEnabledOnlyWithASelection() throws {
        let item = windowMenuItem()
        let plainTitle = item.title
        XCTAssertFalse(try validate(item))
        XCTAssertEqual(item.title, plainTitle)
        try select(0, through: 1)
        XCTAssertTrue(try validate(item))
        XCTAssertTrue(item.title.contains("2"), item.title)
        try click(try tabs()[2])
        XCTAssertFalse(try validate(item))
        XCTAssertEqual(item.title, plainTitle)
    }

    func testWindowMenuItemGetsItsPlainTitleBackWithoutATerminalWindow() throws {
        // With no terminal window in the responder chain, the app delegate
        // validates the item. It must not keep the last count.
        try select(0, through: 1)
        let item = windowMenuItem()
        XCTAssertTrue(try validate(item))
        XCTAssertNotEqual(item.title, PseudoTerminal.titleForMovingSelectedTabsToNewWindow())
        let delegate = try XCTUnwrap(NSApp.delegate as? iTermApplicationDelegate)
        XCTAssertFalse(try validate(item, with: delegate))
        XCTAssertEqual(item.title, PseudoTerminal.titleForMovingSelectedTabsToNewWindow())
    }

    func testASelectedPinnedTabCannotMove() throws {
        // Pinning moves a tab to the front, so pin the first one.
        let all = try tabs()
        all[0].isPinned = true
        XCTAssertTrue(try tabs().first === all[0], "precondition")
        try select(0, through: 1)
        try assertCannotMoveSelection([0, 1])
    }

    func testTheSelectionCannotMoveWithTheLayoutLocked() throws {
        try select(0, through: 1)
        _ = try terminal().perform(NSSelectorFromString("toggleLayoutLocked:"), with: nil)
        defer { _ = try? terminal().perform(NSSelectorFromString("toggleLayoutLocked:"), with: nil) }
        XCTAssertTrue(try terminal().layoutLocked, "precondition")
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, 2, "precondition")
        try assertCannotMoveSelection([0, 1])
    }

    func testTheSelectionCannotMoveDuringATabBarSearch() throws {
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
        try select(0, through: 1)
        try assertCannotMoveSelection([0, 1])
    }

    func testSelectingEveryTabShowsTheMoveDisabled() throws {
        // Moving every tab would just make a copy of this window.
        try select(0, through: 3)
        try assertCannotMoveSelection([0, 1, 2, 3])
    }

    // MARK: - Moving

    func testMovesSelectedTabsInOrderAndKeepsTheActiveTab() throws {
        let all = try tabs()
        try select(keepingActive: 3, through: 1)
        let dest = try moveSelection(rightClicking: all[1])

        let moved = dest.tabs() ?? []
        XCTAssertEqual(moved.count, 3)
        XCTAssertTrue(moved.elementsEqual([all[1], all[2], all[3]], by: ===))
        XCTAssertTrue(dest.currentTab() === all[3])
        let remaining = try tabs()
        XCTAssertTrue(remaining.elementsEqual([all[0]], by: ===))
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, 0)
        XCTAssertEqual(dest.tabBarControl()?.multiSelectedTabViewItems.count, 0)
    }

    // The new window comes to the front and is made key. Only the active app
    // has a key window, and the test host can't make itself active (the
    // iTerm2 that runs the tests is), so the window's key status is checked
    // only when the test host happens to be active. Making the window key
    // and ordering it front also makes it the current terminal, which is
    // checked either way.
    func testTheNewWindowComesToTheFront() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let window = try XCTUnwrap(fixture?.window)
        let all = try tabs()
        try select(keepingActive: 2, through: 1)
        let dest = try moveSelection(rightClicking: all[1])
        let destWindow = try XCTUnwrap(dest.window)

        XCTAssertTrue(destWindow.isVisible)
        // Normal-level windows only: a floating window stays in front of them.
        let ordered = NSApp.orderedWindows.filter { $0.isVisible && $0.level == .normal }
        XCTAssertTrue(ordered.first === destWindow, "the new window is in front of every other: \(ordered)")
        XCTAssertTrue(ordered.contains { $0 === window }, "the old window is still open")
        XCTAssertTrue(iTermController.sharedInstance()?.currentTerminal === dest, "the new window is the current terminal")
        if NSApp.isActive {
            waitUntil("the new window to be key") { destWindow.isKeyWindow }
        }
    }

    private func waitUntil(_ what: String,
                           file: StaticString = #filePath,
                           line: UInt = #line,
                           _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: 30)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for \(what)", file: file, line: line)
                return
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
    }

    func testWholeGroupMovesIntact() throws {
        let all = try tabs()
        try group([all[1], all[2]], id: "G")
        try select(1, through: 3)
        let dest = try moveSelection(rightClicking: all[2])

        XCTAssertEqual(all[1].tabGroupID, "G")
        XCTAssertEqual(all[2].tabGroupID, "G")
        XCTAssertEqual(all[1].tabGroupName, "G")
        XCTAssertNil(all[3].tabGroupID)
        XCTAssertEqual(dest.tabs(inGroup: "G").count, 2)
        XCTAssertEqual(try terminal().tabs(inGroup: "G").count, 0)
    }

    func testPartOfAGroupLeavesTheGroup() throws {
        let all = try tabs()
        try group([all[0], all[1], all[2]], id: "G")
        try select(1, through: 3)
        let dest = try moveSelection(rightClicking: all[1])

        XCTAssertNil(all[1].tabGroupID)
        XCTAssertNil(all[2].tabGroupID)
        XCTAssertNil(all[1].tabGroupName)
        XCTAssertEqual(dest.tabs(inGroup: "G").count, 0)
        // The tab left behind keeps its group.
        XCTAssertEqual(all[0].tabGroupID, "G")
    }

    func testWholeSubgroupWithoutItsParentBecomesTopLevel() throws {
        let all = try tabs()
        try group([all[0]], id: "P")
        try group([all[1], all[2]], id: "S", parent: "P")
        try select(1, through: 2)
        let dest = try moveSelection(rightClicking: all[1])

        XCTAssertEqual(all[1].tabGroupID, "S")
        XCTAssertEqual(all[2].tabGroupID, "S")
        XCTAssertNil(all[1].tabGroupParentID)
        XCTAssertNil(all[2].tabGroupParentID)
        XCTAssertEqual(dest.tabs(inGroup: "S").count, 2)
        XCTAssertEqual(all[0].tabGroupID, "P")
    }

    // MARK: - A selection without the tab on show

    func testMovingASelectionWithoutTheTabOnShow() throws {
        let all = try tabs()
        try select([1, 3], showing: 0)
        let item = windowMenuItem()
        XCTAssertTrue(try validate(item))
        XCTAssertTrue(item.title.contains("2"), item.title)
        let dest = try moveSelection(rightClicking: all[3])

        let moved = dest.tabs() ?? []
        XCTAssertTrue(moved.elementsEqual([all[1], all[3]], by: ===))
        // The first moved tab is on show in the new window, and this window
        // keeps showing its tab.
        XCTAssertTrue(dest.currentTab() === all[1])
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[2]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[0])
    }

    // MARK: - The Window menu

    private func menuItems(in menu: NSMenu, action: Selector) -> [NSMenuItem] {
        var result: [NSMenuItem] = []
        for item in menu.items {
            if item.action == action {
                result.append(item)
            }
            if let submenu = item.submenu {
                result.append(contentsOf: menuItems(in: submenu, action: action))
            }
        }
        return result
    }

    func testTheWindowMenuHasTheItemUnderMoveTab() throws {
        let mainMenu = try XCTUnwrap(NSApp.mainMenu)
        let item = try XCTUnwrap(menuItems(in: mainMenu, action: moveSelected).first)
        let moveTabMenu = try XCTUnwrap(item.menu)
        // Next to Move Tab to New Window.
        XCTAssertTrue(moveTabMenu.items.contains { $0.action == NSSelectorFromString("moveTabToNewWindow:") })
        XCTAssertEqual(item.title, PseudoTerminal.titleForMovingSelectedTabsToNewWindow())
    }

    func testTheWindowMenuItemMovesTheSelection() throws {
        let all = try tabs()
        try select(keepingActive: 2, through: 1)
        let item = windowMenuItem()
        XCTAssertTrue(try validate(item))
        _ = try terminal().perform(moveSelected, with: item)
        let dest = try XCTUnwrap(all[1].realParentWindow() as? PseudoTerminal)
        XCTAssertFalse(dest === (try terminal()), "The tabs did not move")
        if !(dest === (try terminal())) {
            newWindows.append(dest)
        }
        XCTAssertTrue((dest.tabs() ?? []).elementsEqual([all[1], all[2]], by: ===))
        XCTAssertTrue(dest.currentTab() === all[2])
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[3]], by: ===))
    }

    // MARK: - More groups

    private func srgb(_ color: NSColor?) -> [CGFloat]? {
        guard let color = color?.usingColorSpace(.sRGB) else {
            return nil
        }
        return [color.redComponent, color.greenComponent, color.blueComponent].map { ($0 * 255).rounded() }
    }

    func testAWholeGroupKeepsItsColorInTheNewWindow() throws {
        let all = try tabs()
        try group([all[1], all[2]], id: "G")
        let color = srgb(all[1].tabGroupColor)
        XCTAssertNotNil(color, "precondition")
        try select(1, through: 3)
        let dest = try moveSelection(rightClicking: all[2])
        let moved = dest.tabs(inGroup: "G") ?? []
        XCTAssertEqual(moved.count, 2)
        for tab in moved {
            XCTAssertEqual(tab.tabGroupName, "G")
            XCTAssertEqual(srgb(tab.tabGroupColor), color)
        }
    }

    func testAWholeParentGroupMovesWithItsSubgroupNested() throws {
        let all = try tabs()
        try group([all[0]], id: "P")
        try group([all[1], all[2]], id: "S", parent: "P")
        try select(0, through: 2)
        let dest = try moveSelection(rightClicking: all[0])

        XCTAssertTrue((dest.tabs() ?? []).elementsEqual([all[0], all[1], all[2]], by: ===))
        XCTAssertEqual(all[0].tabGroupID, "P")
        XCTAssertEqual(all[1].tabGroupID, "S")
        XCTAssertEqual(all[2].tabGroupID, "S")
        XCTAssertEqual(all[1].tabGroupParentID, "P")
        XCTAssertEqual(all[2].tabGroupParentID, "P")
        XCTAssertTrue(try tabs().elementsEqual([all[3]], by: ===))
    }

    func testTabsOfAGroupCollapsedAfterSelectingAreNotMoved() throws {
        let all = try tabs()
        try group([all[1]], id: "G")
        try select(0, through: 2)
        XCTAssertFalse(try terminal().currentTab() === all[1], "precondition: a collapsing group's tab isn't shown")
        _ = try terminal().perform(NSSelectorFromString("collapseTabGroup:"), with: "G")
        XCTAssertTrue(all[1].isTabGroupCollapsed("G"), "precondition")
        let selected = try tabBar().multiSelectedTabViewItems
        XCTAssertTrue(selected.elementsEqual([all[0], all[2]].compactMap(\.tabViewItem), by: ===))
        let dest = try moveSelection(rightClicking: all[0])
        XCTAssertTrue((dest.tabs() ?? []).elementsEqual([all[0], all[2]], by: ===))
        XCTAssertTrue(try tabs().elementsEqual([all[1], all[3]], by: ===))
    }

    // When the active tab moves, this window shows a tab that stays, chosen
    // before anything moves. Letting each removal pick a neighbor would select
    // the tab in collapsed G, the right-hand neighbor, and expand G.
    func testMovingTheActiveTabDoesNotExpandACollapsedGroupLeftBehind() throws {
        let all = try tabs()
        try group([all[3]], id: "G")
        try select(keepingActive: 2, through: 1)
        _ = try terminal().perform(NSSelectorFromString("collapseTabGroup:"), with: "G")
        XCTAssertTrue(all[3].isTabGroupCollapsed("G"), "precondition")
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, 2, "precondition")

        let dest = try moveSelection(rightClicking: all[1])

        XCTAssertTrue((dest.tabs() ?? []).elementsEqual([all[1], all[2]], by: ===))
        XCTAssertTrue(dest.currentTab() === all[2])
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[3]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[0])
        XCTAssertTrue(all[3].isTabGroupCollapsed("G"))
    }

    // With nothing else left to show, the tab in a collapsed group is shown,
    // which expands its group, as when the active tab moves away alone.
    func testMovingTheActiveTabShowsACollapsedTabWhenNothingElseIsLeft() throws {
        let all = try tabs()
        try group([all[3]], id: "G")
        try select(keepingActive: 2, through: 0)
        _ = try terminal().perform(NSSelectorFromString("collapseTabGroup:"), with: "G")
        XCTAssertTrue(all[3].isTabGroupCollapsed("G"), "precondition")

        _ = try moveSelection(rightClicking: all[0])

        XCTAssertTrue(try tabs().elementsEqual([all[3]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[3])
        XCTAssertFalse(all[3].isTabGroupCollapsed("G"))
    }

    // MARK: - Undo

    func testMovingTabsLeavesNothingToUndo() throws {
        let all = try tabs()
        let undoManager = try XCTUnwrap(try terminal().window?.undoManager)
        let couldUndo = undoManager.canUndo
        let undoName = undoManager.undoActionName
        try select(1, through: 2)
        let dest = try moveSelection(rightClicking: all[1])
        XCTAssertEqual(undoManager.canUndo, couldUndo)
        XCTAssertEqual(undoManager.undoActionName, undoName)
        XCTAssertNotEqual(dest.window?.undoManager?.canUndo, true)
    }
}
