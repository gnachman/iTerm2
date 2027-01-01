//
//  MultiTabSelectionActionsTests.swift
//  ModernTests
//
//  After selecting several tabs by Shift-clicking, the context menu of
//  one of them offers Close N Tabs, Duplicate N Tabs, Close Other Tabs, Pin or
//  Unpin N Tabs, Save N Tabs as Window Arrangement…, and a Tab Color that
//  applies to all of them. These tests drive a real terminal window and the
//  real tab bar.
//
//  Closing asks first through iTermWarning, which these tests answer with a
//  warning handler (no alert is shown): Close or Cancel, and how many times it
//  asked. Saving an arrangement asks for a name, so the tests check the
//  arrangement the action would save instead of choosing the menu item.
//

import XCTest
@testable import iTerm2SharedARC

final class MultiTabSelectionActionsTests: XCTestCase, iTermWarningHandler {
    private var fixture: TerminalWindowTestFixture?
    private var savedConfirmClosingMultipleTabs: Bool?
    private var warningResponse = NSApplication.ModalResponse.alertFirstButtonReturn
    private var warningsShown = 0
    private var warningTexts = [String]()
    private var appWasActive = false

    override func setUp() {
        super.setUp()
        appWasActive = NSApp.isActive
        warningsShown = 0
        warningTexts = []
        warningResponse = .alertFirstButtonReturn
        iTermWarning.setWarningHandler(self)
        // Closing several tabs asks only if a tab would ask on its own.
        savedConfirmClosingMultipleTabs = iTermPreferences.bool(forKey: kPreferenceKeyConfirmClosingMultipleTabs)
        iTermPreferences.setBool(false, forKey: kPreferenceKeyConfirmClosingMultipleTabs)
        let fixture = TerminalWindowTestFixture()
        // Four tabs in all: more don't fit in the fixture's window, and a tab
        // in the overflow menu can't be selected.
        for _ in 0..<3 {
            fixture.addTab()
        }
        self.fixture = fixture
    }

    override func tearDown() {
        fixture?.close()
        fixture = nil
        if let savedConfirmClosingMultipleTabs {
            iTermPreferences.setBool(savedConfirmClosingMultipleTabs, forKey: kPreferenceKeyConfirmClosingMultipleTabs)
            self.savedConfirmClosingMultipleTabs = nil
        }
        // nil goes back to real alerts.
        iTermWarning.setWarningHandler(nil)
        // Launching a real process can activate the app. Not conditional on
        // NSApp.isActive: an activation a test asked for may not have been
        // handled yet, and would land during the next test.
        if !appWasActive {
            NSApp.deactivate()
        }
        super.tearDown()
    }

    func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
        warningsShown += 1
        warningTexts.append(alert.messageText + "\n" + alert.informativeText)
        return warningResponse
    }

    // MARK: - Helpers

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

    private func items(in menu: NSMenu, action: String) -> [NSMenuItem] {
        return menu.items.filter { $0.action == NSSelectorFromString(action) }
    }

    private func item(in menu: NSMenu, action: String) throws -> NSMenuItem {
        return try XCTUnwrap(items(in: menu, action: action).first, "No \(action) item")
    }

    // PseudoTerminal doesn't declare NSMenuItemValidation to Swift, so look
    // the method up dynamically.
    private func validate(_ item: NSMenuItem) throws -> Bool {
        return try XCTUnwrap((try terminal() as AnyObject).validateMenuItem?(item))
    }

    // Choose `action`'s item in the context menu of `tab`.
    private func choose(_ action: String, rightClicking tab: PTYTab) throws {
        let menuItem = try item(in: try contextMenu(for: tab), action: action)
        XCTAssertTrue(try validate(menuItem), "\(action) is disabled")
        _ = try terminal().perform(NSSelectorFromString(action), with: menuItem)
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

    // Name each tab after its window index so copies can be told apart.
    private func nameTabs() throws -> [PTYTab] {
        let all = try tabs()
        for (i, tab) in all.enumerated() {
            tab.titleOverride = "T\(i)"
        }
        return all
    }

    private func names(_ tabs: [PTYTab]) -> [String] {
        return tabs.map { $0.titleOverride ?? "?" }
    }

    // MARK: - The menu

    func testContextMenuOnASelectedTabActsOnTheSelection() throws {
        try select(1, through: 3)
        let clicked = try tabs()[2]
        let menu = try contextMenu(for: clicked)
        let expectations: [(selection: String, single: String)] = [
            ("closeSelectedTabs:", "closeTabContextualMenuAction:"),
            ("duplicateSelectedTabs:", "duplicateTab:"),
            ("saveSelectedTabsAsWindowArrangement:", "saveTabAsWindowArrangement:"),
            ("closeTabsOutsideSelection:", "closeOtherTabs:"),
            ("toggleSelectedTabsPinned:", "togglePinTab:")]
        for (selection, single) in expectations {
            let menuItem = try item(in: menu, action: selection)
            XCTAssertEqual(items(in: menu, action: single).count, 0, single)
            XCTAssertTrue(try validate(menuItem), selection)
            if selection != "closeTabsOutsideSelection:" {
                XCTAssertTrue(menuItem.title.contains("3"), "\(selection): \(menuItem.title)")
            }
        }
        let selectedItems = try tabs().enumerated().filter { [1, 2, 3].contains($0.offset) }.map { $0.element.tabViewItem }
        let closeItem = try item(in: menu, action: "closeSelectedTabs:")
        let represented = try XCTUnwrap(closeItem.representedObject as? [NSTabViewItem])
        XCTAssertTrue(represented.elementsEqual(selectedItems, by: ===), "the selected tabs, in window order")
        XCTAssertEqual(try item(in: menu, action: "closeTabsOutsideSelection:").title,
                       String(localized: "PseudoTerminal.CloseOtherTabs",
                              defaultValue: "Close Other Tabs",
                              comment: "Menu item that closes every tab except the right-clicked tab, except the selected tabs when several are selected, or (in a tab group’s menu) except the group"))
        XCTAssertTrue(try item(in: menu, action: "toggleSelectedTabsPinned:").title.hasPrefix("Pin"))
        let color = try item(in: menu, action: "changeTabColorToMenuAction:")
        XCTAssertEqual((color.representedObject as? [NSTabViewItem])?.count, 3)
    }

    func testItemsThatStayAboutTheClickedTab() throws {
        try select(0, through: 2)
        let clicked = try tabs()[1]
        let menu = try contextMenu(for: clicked)
        for action in ["renameTabContextualMenuAction:", "editSession:", "newTabToTheRight:", "closeTabsToTheRight:"] {
            let menuItem = try item(in: menu, action: action)
            XCTAssertTrue((menuItem.representedObject as? NSTabViewItem) === clicked.tabViewItem, action)
        }
    }

    func testContextMenuOnAnUnselectedTabActsOnItAlone() throws {
        try select(0, through: 1)
        let menu = try contextMenu(for: try tabs()[3])
        for action in ["closeSelectedTabs:", "duplicateSelectedTabs:", "saveSelectedTabsAsWindowArrangement:",
                       "closeTabsOutsideSelection:", "toggleSelectedTabsPinned:"] {
            XCTAssertEqual(items(in: menu, action: action).count, 0, action)
        }
        for action in ["closeTabContextualMenuAction:", "duplicateTab:", "saveTabAsWindowArrangement:",
                       "closeOtherTabs:", "togglePinTab:"] {
            XCTAssertEqual(items(in: menu, action: action).count, 1, action)
        }
        let color = try item(in: menu, action: "changeTabColorToMenuAction:")
        XCTAssertTrue(color.representedObject is NSTabViewItem)
    }

    func testWithoutASelectionTheMenuIsUnchanged() throws {
        let menu = try contextMenu(for: try tabs()[1])
        XCTAssertEqual(items(in: menu, action: "closeTabContextualMenuAction:").first?.title,
                       String(localized: "PseudoTerminal.CloseTab", defaultValue: "Close Tab", comment: "Menu item that closes a tab"))
        XCTAssertEqual(items(in: menu, action: "closeSelectedTabs:").count, 0)
    }

    func testUnpinWhenTheClickedTabIsPinned() throws {
        // Pinning moves a tab to the front, so pin the first one.
        let all = try tabs()
        all[0].isPinned = true
        try select(0, through: 1)
        let title = try item(in: try contextMenu(for: all[0]), action: "toggleSelectedTabsPinned:").title
        XCTAssertTrue(title.hasPrefix("Unpin"), title)
    }

    func testCloseOtherTabsIsMissingWhenEveryOtherTabIsPinned() throws {
        let all = try tabs()
        all[0].isPinned = true
        all[1].isPinned = true
        try select(2, through: 3)
        let menu = try contextMenu(for: all[3])
        XCTAssertEqual(items(in: menu, action: "closeTabsOutsideSelection:").count, 0)
        XCTAssertEqual(items(in: menu, action: "closeOtherTabs:").count, 0)
    }

    func testLockedLayoutDisablesClosingAndDuplicating() throws {
        try select(0, through: 1)
        _ = try terminal().perform(NSSelectorFromString("toggleLayoutLocked:"), with: nil)
        defer { _ = try? terminal().perform(NSSelectorFromString("toggleLayoutLocked:"), with: nil) }
        XCTAssertTrue(try terminal().layoutLocked, "precondition")
        let menu = try contextMenu(for: try tabs()[0])
        for action in ["closeSelectedTabs:", "duplicateSelectedTabs:", "closeTabsOutsideSelection:"] {
            XCTAssertFalse(try validate(try item(in: menu, action: action)), action)
        }
    }

    // MARK: - Close

    func testCloseClosesEverySelectedTab() throws {
        let all = try tabs()
        try select(1, through: 3)
        try choose("closeSelectedTabs:", rightClicking: all[2])
        XCTAssertTrue(try tabs().elementsEqual([all[0]], by: ===))
        XCTAssertEqual(warningsShown, 0, "no tab asks to be confirmed")
    }

    func testClosingAPinnedTabAsksFirst() throws {
        let all = try tabs()
        all[0].isPinned = true
        try select(0, through: 1)
        warningResponse = .alertSecondButtonReturn
        try choose("closeSelectedTabs:", rightClicking: all[1])
        XCTAssertEqual(warningsShown, 1, "asks once for all the tabs")
        XCTAssertEqual(try tabs().count, 4, "cancelled")
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, 2, "still selected after cancelling")

        warningResponse = .alertFirstButtonReturn
        try choose("closeSelectedTabs:", rightClicking: all[1])
        XCTAssertEqual(warningsShown, 2)
        XCTAssertTrue(try tabs().elementsEqual([all[2], all[3]], by: ===))
    }

    // A tab running a job asks before closing. Launching a real process puts
    // a window on screen in a way that may make the test host active, so this
    // runs only with ITERM2_ONSCREEN_TESTS=1.
    func testClosingATabRunningAJobAsksOnceAndNamesTheJob() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        // Three tabs and the tab running the job: more don't fit.
        fixture?.close()
        let fixture = TerminalWindowTestFixture()
        for _ in 0..<2 {
            fixture.addTab()
        }
        self.fixture = fixture
        let session = try launchTab(running: "sleep 100; true")
        let all = try tabs()
        XCTAssertEqual(all.count, 4, "precondition")
        XCTAssertTrue(all[3].sessions()?.contains { $0 === session } ?? false, "precondition: the job's tab is last")
        try select(1, through: 3)
        let selected = all[1...3].compactMap(\.tabViewItem)

        warningResponse = .alertSecondButtonReturn
        try choose("closeSelectedTabs:", rightClicking: all[2])
        XCTAssertEqual(warningsShown, 1, "one warning for all the tabs")
        let text = try XCTUnwrap(warningTexts.first)
        XCTAssertTrue(text.contains("sleep"), "the warning names the job: \(text)")
        XCTAssertTrue(try tabs().elementsEqual(all, by: ===), "Cancel keeps every tab open")
        XCTAssertTrue(try tabBar().multiSelectedTabViewItems.elementsEqual(selected, by: ===),
                      "Cancel keeps the tabs selected")

        warningResponse = .alertFirstButtonReturn
        try choose("closeSelectedTabs:", rightClicking: all[2])
        XCTAssertEqual(warningsShown, 2)
        XCTAssertTrue(try tabs().elementsEqual([all[0]], by: ===), "Close closes every selected tab")
    }

    // Adds a tab to the fixture's window whose session runs `script` with
    // /bin/sh, and waits until the script's first command is running as a job
    // of the session. The tab closes in tear-down if the test leaves it open.
    private func launchTab(running script: String) throws -> PTYSession {
        let terminal = try terminal()
        var profile = (ProfileModel.sharedInstance()?.defaultProfile() as? [AnyHashable: Any]) ?? [:]
        profile[KEY_GUID] = UUID().uuidString
        profile[KEY_CUSTOM_COMMAND] = kProfilePreferenceCommandTypeCustomValue
        profile[KEY_COMMAND_LINE] = "/bin/sh -c \"\(script)\""
        profile[KEY_PROMPT_CLOSE] = PROMPT_EX_JOBS
        profile[KEY_JOBS] = [String]()
        var launched: PTYSession?
        iTermSessionLauncher.launchBookmark(profile, in: terminal, respectTabbingMode: false) { launched = $0 }
        waitUntil("the session to launch") { launched != nil }
        let session = try XCTUnwrap(launched)
        // Closing the tab before the job ends is what the test is about; the
        // session must not ask about having ended soon after it started.
        session.isSingleUseSession = true
        addTeardownBlock { [weak session] in
            guard let session, session.delegate != nil else {
                return
            }
            session.terminate()
        }
        let job = try XCTUnwrap(script.split(separator: " ").first.map(String.init))
        waitUntil("\(job) to run in the session") {
            session.childJobNameTuples.contains { $0.firstObject.map { String($0) } == job }
        }
        return session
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

    func testTheMultipleTabsSettingAsksOnce() throws {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyConfirmClosingMultipleTabs)
        let all = try tabs()
        try select(1, through: 3)
        try choose("closeSelectedTabs:", rightClicking: all[3])
        XCTAssertEqual(warningsShown, 1)
        XCTAssertTrue(try tabs().elementsEqual([all[0]], by: ===))
    }

    func testCloseSkipsATabThatClosedWhileTheMenuWasOpen() throws {
        let all = try tabs()
        try select(0, through: 2)
        let menuItem = try item(in: try contextMenu(for: all[0]), action: "closeSelectedTabs:")
        try terminal().close(all[1])
        _ = try terminal().perform(NSSelectorFromString("closeSelectedTabs:"), with: menuItem)
        XCTAssertTrue(try tabs().elementsEqual([all[3]], by: ===))
    }

    // MARK: - Close Other Tabs

    func testCloseOtherTabsKeepsEverySelectedTab() throws {
        let all = try tabs()
        try select(1, through: 2)
        try choose("closeTabsOutsideSelection:", rightClicking: all[1])
        XCTAssertTrue(try tabs().elementsEqual([all[1], all[2]], by: ===))
    }

    func testCloseOtherTabsSparesPinnedTabs() throws {
        let all = try tabs()
        all[0].isPinned = true
        try select(2, through: 3)
        try choose("closeTabsOutsideSelection:", rightClicking: all[2])
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[2], all[3]], by: ===))
    }

    // MARK: - New tabs inside a group

    func testNewTabCanAppendInsideTheActiveGroup() throws {
        let saved = iTermPreferences.bool(forKey: kPreferenceKeyNewTabsOpenAtEndOfTabBar)
        iTermPreferences.setBool(true, forKey: kPreferenceKeyNewTabsOpenAtEndOfTabBar)
        defer { iTermPreferences.setBool(saved, forKey: kPreferenceKeyNewTabsOpenAtEndOfTabBar) }
        let original = try tabs()
        try click(original[0])
        try group([original[0], original[1]], id: "App")
        try group([original[2], original[3]], id: "Docs")
        let window = try terminal()
        XCTAssertTrue(window.currentTab() === original[0])
        let delegate = try XCTUnwrap(NSApp.delegate)
        let action = NSSelectorFromString("newSession:")
        try withAdvancedSetting("NewTabsOpenAtEndOfCurrentGroup", true) {
            for n in 1...2 {
                XCTAssertTrue(NSApp.sendAction(action, to: delegate, from: nil))
                let deadline = Date().addingTimeInterval(5)
                while window.tabs(inGroup: "App").count < 2 + n && Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.01))
                }
                let updated = try tabs()
                XCTAssertEqual(updated.map { $0.tabGroupID ?? "-" },
                               Array(repeating: "App", count: 2 + n) + ["Docs", "Docs"])
                XCTAssertTrue(updated.last === original.last)
                XCTAssertTrue(window.currentTab() === updated.dropLast(2).last)
            }
        }
    }

    // MARK: - Duplicate

    func testCopiesGoAfterTheLastSelectedTabInOrder() throws {
        try withAdvancedSetting("DuplicatedTabsOpenAdjacentToOriginal", true) {
            let all = try nameTabs()
            // With T0 active, copies placed after the active tab would go
            // elsewhere.
            try select(keepingActive: 0, through: 2)
            try choose("duplicateSelectedTabs:", rightClicking: all[0])
            XCTAssertEqual(names(try tabs()), ["T0", "T1", "T2", "T0", "T1", "T2", "T3"])
            let now = try tabs()
            XCTAssertFalse(now[3] === all[0], "a copy, not the original")
            XCTAssertFalse(now[4] === all[1], "a copy, not the original")
            XCTAssertFalse(now[5] === all[2], "a copy, not the original")
        }
    }

    // With duplicated tabs not opening next to the original, the copies go
    // where new tabs go, as one copy would, in the same order.
    private func duplicateWhereNewTabsGo(atEnd: Bool) throws -> [String] {
        let saved = iTermPreferences.bool(forKey: kPreferenceKeyNewTabsOpenAtEndOfTabBar)
        iTermPreferences.setBool(atEnd, forKey: kPreferenceKeyNewTabsOpenAtEndOfTabBar)
        defer { iTermPreferences.setBool(saved, forKey: kPreferenceKeyNewTabsOpenAtEndOfTabBar) }
        var result: [String] = []
        try withAdvancedSetting("DuplicatedTabsOpenAdjacentToOriginal", false) {
            let all = try nameTabs()
            try select(keepingActive: 0, through: 2)
            try choose("duplicateSelectedTabs:", rightClicking: all[0])
            result = names(try tabs())
        }
        return result
    }

    func testCopiesGoAfterTheActiveTabWhenNotAdjacent() throws {
        XCTAssertEqual(try duplicateWhereNewTabsGo(atEnd: false), ["T0", "T0", "T1", "T2", "T1", "T2", "T3"])
    }

    func testCopiesGoAtTheEndWhenNotAdjacent() throws {
        XCTAssertEqual(try duplicateWhereNewTabsGo(atEnd: true), ["T0", "T1", "T2", "T3", "T0", "T1", "T2"])
    }

    func testACopyStaysInItsTabsGroup() throws {
        let all = try nameTabs()
        try group([all[1], all[2]], id: "G")
        try select(0, through: 1)
        try choose("duplicateSelectedTabs:", rightClicking: all[0])
        let now = try tabs()
        // The copies go after group G. The copy of T1 joins G, so it moves
        // next to G's other tabs, ahead of the copy of T0.
        XCTAssertEqual(names(now), ["T0", "T1", "T2", "T1", "T0", "T3"])
        XCTAssertEqual(now.map { $0.tabGroupID ?? "-" }, ["-", "G", "G", "G", "-", "-"])
        XCTAssertEqual(try terminal().tabs(inGroup: "G").count, 3)
    }

    func testCopiesOfPinnedAndUnpinnedTabsAreUnpinned() throws {
        let all = try nameTabs()
        all[0].isPinned = true
        try select(0, through: 1)
        try choose("duplicateSelectedTabs:", rightClicking: all[1])
        let now = try tabs()
        XCTAssertEqual(names(now), ["T0", "T1", "T0", "T1", "T2", "T3"])
        XCTAssertEqual(now.map(\.isPinned), [true, false, false, false, false, false])
    }

    func testCopiesOfPinnedTabsStayPinned() throws {
        let all = try nameTabs()
        all[0].isPinned = true
        all[1].isPinned = true
        try select(0, through: 1)
        try choose("duplicateSelectedTabs:", rightClicking: all[1])
        let now = try tabs()
        XCTAssertEqual(names(now), ["T0", "T1", "T0", "T1", "T2", "T3"])
        XCTAssertEqual(now.map(\.isPinned), [true, true, true, true, false, false])
    }

    // MARK: - Save as Window Arrangement

    private func savedArrangement(rightClicking tab: PTYTab) throws -> [AnyHashable: Any] {
        let menuItem = try item(in: try contextMenu(for: tab), action: "saveSelectedTabsAsWindowArrangement:")
        XCTAssertTrue(try validate(menuItem))
        let targets = try XCTUnwrap(try terminal().perform(NSSelectorFromString("selectionTargetsForMenuItem:"),
                                                           with: menuItem)?.takeUnretainedValue())
        let arrangement = try terminal().perform(NSSelectorFromString("arrangementForSelectionTargets:"),
                                                 with: targets)?.takeUnretainedValue()
        return try XCTUnwrap(arrangement as? [AnyHashable: Any])
    }

    private func tabArrangements(_ arrangement: [AnyHashable: Any]) throws -> [[AnyHashable: Any]] {
        return try XCTUnwrap(arrangement["Tabs"] as? [[AnyHashable: Any]])
    }

    func testArrangementHoldsTheSelectedTabsInOrder() throws {
        let all = try nameTabs()
        try select(3, through: 1)
        let tabsSaved = try tabArrangements(try savedArrangement(rightClicking: all[2]))
        XCTAssertEqual(tabsSaved.map { $0["Title Override"] as? String }, ["T1", "T2", "T3"])
    }

    // The saved arrangement should open with the active tab selected: its
    // position among the saved tabs, not its window index.
    private func assertSelectedTabIndex(selectingActive active: Int,
                                        through other: Int,
                                        expected: Int,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) throws {
        let all = try nameTabs()
        try select(keepingActive: active, through: other)
        let arrangement = try savedArrangement(rightClicking: all[active])
        let saved = try tabArrangements(arrangement)
        let selectedIndex = try XCTUnwrap(arrangement["Selected Tab Index"] as? Int, file: file, line: line)
        XCTAssertEqual(selectedIndex, expected, file: file, line: line)
        XCTAssertEqual(saved[selectedIndex]["Title Override"] as? String, "T\(active)", file: file, line: line)
    }

    func testArrangementSelectsTheActiveTabWhenItIsFirst() throws {
        try assertSelectedTabIndex(selectingActive: 1, through: 3, expected: 0)
    }

    func testArrangementSelectsTheActiveTabWhenItIsLast() throws {
        try assertSelectedTabIndex(selectingActive: 3, through: 1, expected: 2)
    }

    func testArrangementKeepsOnlyWholeGroups() throws {
        let all = try nameTabs()
        try group([all[0], all[1]], id: "A")
        try group([all[2], all[3]], id: "B")
        try select(0, through: 2)
        let tabsSaved = try tabArrangements(try savedArrangement(rightClicking: all[0]))
        // All of A is selected, but only part of B.
        XCTAssertEqual(tabsSaved.map { $0["Tab Group ID"] as? String }, ["A", "A", nil])
        XCTAssertNil(tabsSaved[2]["Tab Group Name"])
    }

    func testArrangementMakesAWholeSubgroupTopLevel() throws {
        let all = try nameTabs()
        try group([all[0]], id: "P")
        try group([all[1], all[2]], id: "S", parent: "P")
        try select(1, through: 3)
        let tabsSaved = try tabArrangements(try savedArrangement(rightClicking: all[1]))
        XCTAssertEqual(tabsSaved.map { $0["Tab Group ID"] as? String }, ["S", "S", nil])
        XCTAssertEqual(tabsSaved.map { $0["Tab Group Parent ID"] as? String }, [nil, nil, nil])
    }

    // MARK: - Pin and Unpin

    func testPinPinsEverySelectedTabInOrder() throws {
        let all = try nameTabs()
        try select(2, through: 3)
        try choose("toggleSelectedTabsPinned:", rightClicking: all[3])
        let now = try tabs()
        XCTAssertEqual(names(now), ["T2", "T3", "T0", "T1"])
        XCTAssertEqual(now.map(\.isPinned), [true, true, false, false])
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, 0)
    }

    func testUnpinUnpinsEverySelectedTabInOrder() throws {
        let all = try nameTabs()
        all[0].isPinned = true
        all[1].isPinned = true
        all[2].isPinned = true
        try select(0, through: 1)
        try choose("toggleSelectedTabsPinned:", rightClicking: all[0])
        let now = try tabs()
        XCTAssertEqual(names(now), ["T2", "T0", "T1", "T3"])
        XCTAssertEqual(now.map(\.isPinned), [true, false, false, false])
    }

    func testPinningASelectedTabPinsItsWholeGroup() throws {
        let all = try nameTabs()
        try group([all[2], all[3]], id: "G")
        try select(1, through: 2)
        // It counts T3 too, which goes along with its group.
        let title = try item(in: try contextMenu(for: all[1]), action: "toggleSelectedTabsPinned:").title
        XCTAssertTrue(title.contains("3"), title)
        try choose("toggleSelectedTabsPinned:", rightClicking: all[1])
        let now = try tabs()
        XCTAssertEqual(names(now), ["T1", "T2", "T3", "T0"])
        XCTAssertEqual(now.map(\.isPinned), [true, true, true, false])
    }

    // MARK: - Tab Color

    func testTabColorColorsEverySelectedTab() throws {
        let all = try tabs()
        try select(1, through: 2)
        let menuItem = try item(in: try contextMenu(for: all[2]), action: "changeTabColorToMenuAction:")
        let colors = try XCTUnwrap(menuItem.view as? ColorsMenuItemView)
        // A swatch click sets the view's color, then sends the action.
        colors.setValue(NSColor.systemRed, forKey: "color")
        _ = try terminal().perform(NSSelectorFromString("changeTabColorToMenuAction:"), with: menuItem)
        XCTAssertEqual(all.map { $0.activeSession?.tabColor != nil }, [false, true, true, false])
        // The color picker opened from the same item colors the same tabs.
        let selected = [all[1], all[2]].compactMap(\.tabViewItem)
        XCTAssertEqual(PseudoTerminal.colorPickerTarget(for: menuItem), .tabs(selected))
    }

    func testColorPickerColorsOnlyTheSelectedTabsStillOpen() throws {
        let all = try tabs()
        let terminal = try terminal()
        terminal.setColorPickerTarget(.tabs([all[0], all[2]].compactMap(\.tabViewItem)))
        terminal.close(all[0])
        terminal.applyTabColor(.systemRed)
        XCTAssertEqual(try tabs().map { $0.activeSession?.tabColor != nil }, [false, true, false])
    }

    func testColorPickerColorsNothingWhenEverySelectedTabClosed() throws {
        let all = try tabs()
        let terminal = try terminal()
        terminal.setColorPickerTarget(.tabs([all[1], all[2]].compactMap(\.tabViewItem)))
        terminal.close(all[1])
        terminal.close(all[2])
        terminal.applyTabColor(.systemRed)
        XCTAssertEqual(try tabs().map { $0.activeSession?.tabColor != nil }, [false, false],
                       "no unselected tab, such as the current one, takes the color")
    }

    // MARK: - A selection without the tab on show

    func testMenuCountsTheSelectionWithoutTheTabOnShow() throws {
        let all = try tabs()
        try select([1, 3], showing: 0)
        let menu = try contextMenu(for: all[3])
        for action in ["closeSelectedTabs:", "duplicateSelectedTabs:", "saveSelectedTabsAsWindowArrangement:",
                       "toggleSelectedTabsPinned:"] {
            let menuItem = try item(in: menu, action: action)
            XCTAssertTrue(menuItem.title.contains("2"), "\(action): \(menuItem.title)")
            XCTAssertTrue(try validate(menuItem), action)
        }
        let represented = try XCTUnwrap(try item(in: menu, action: "closeSelectedTabs:").representedObject as? [NSTabViewItem])
        XCTAssertTrue(represented.elementsEqual([all[1], all[3]].compactMap(\.tabViewItem), by: ===))
    }

    func testRightClickingTheUnselectedTabOnShowActsOnItAloneAndKeepsTheSelection() throws {
        let all = try tabs()
        try select([1, 3], showing: 0)
        let menu = try contextMenu(for: all[0])
        XCTAssertEqual(items(in: menu, action: "closeSelectedTabs:").count, 0)
        XCTAssertEqual(items(in: menu, action: "closeTabContextualMenuAction:").count, 1)
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, 2)
    }

    func testCloseLeavesTheTabOnShowOpenAndShown() throws {
        let all = try tabs()
        try select([1, 3], showing: 0)
        try choose("closeSelectedTabs:", rightClicking: all[1])
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[2]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[0])
    }

    func testCloseOtherTabsClosesTheTabOnShowAndShowsTheFirstSelectedTab() throws {
        let all = try tabs()
        try select([1, 3], showing: 0)
        try choose("closeTabsOutsideSelection:", rightClicking: all[3])
        XCTAssertTrue(try tabs().elementsEqual([all[1], all[3]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[1])
    }

    func testCloseOtherTabsDoesNotShowAPinnedTabThatWasNotSelected() throws {
        let all = try tabs()
        all[0].isPinned = true
        try select([2, 3], showing: 1)
        try choose("closeTabsOutsideSelection:", rightClicking: all[3])
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[2], all[3]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[2])
    }

    // The first selected tab is shown before the tab on show closes, so
    // closing it never switches to a neighbor. Switching to a tab in a
    // collapsed group would expand the group.
    func testCloseOtherTabsDoesNotExpandACollapsedGroupNextToTheTabOnShow() throws {
        for moveLeft in [true, false] {
            fixture?.close()
            let fixture = TerminalWindowTestFixture()
            for _ in 0..<3 {
                fixture.addTab()
            }
            self.fixture = fixture
            try withAdvancedSetting("MoveLeftAfterClosingTab", moveLeft) {
                let all = try tabs()
                all[0].isPinned = true
                try terminal().addTab(all[0],
                                      toTabGroupWithID: "G",
                                      name: "G",
                                      color: .systemBlue,
                                      collapsed: true,
                                      parentGroupID: nil,
                                      parentName: nil,
                                      parentColor: nil,
                                      parentCollapsed: false,
                                      deferringExpansion: false)
                XCTAssertTrue(all[0].isTabGroupCollapsed("G"), "precondition")
                try select([2, 3], showing: 1)
                try choose("closeTabsOutsideSelection:", rightClicking: all[3])
                XCTAssertTrue(try tabs().elementsEqual([all[0], all[2], all[3]], by: ===), "moveLeft=\(moveLeft)")
                XCTAssertTrue(try terminal().currentTab() === all[2], "moveLeft=\(moveLeft)")
                XCTAssertTrue(all[0].isTabGroupCollapsed("G"), "moveLeft=\(moveLeft)")
                // Showing another tab ends the selection, as any change of the
                // tab on show does.
                XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, 0, "moveLeft=\(moveLeft)")
            }
        }
    }

    func testCloseOtherTabsKeepsTheSelectionWhenTheTabOnShowIsSelected() throws {
        let all = try tabs()
        try select([1, 2], showing: 1)
        try choose("closeTabsOutsideSelection:", rightClicking: all[2])
        XCTAssertTrue(try tabs().elementsEqual([all[1], all[2]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[1])
        let selected = try tabBar().multiSelectedTabViewItems
        XCTAssertTrue(selected.elementsEqual([all[1], all[2]].compactMap(\.tabViewItem), by: ===))
    }

    func testCloseOtherTabsKeepsAPinnedTabOnShow() throws {
        let all = try tabs()
        all[0].isPinned = true
        try select([2, 3], showing: 0)
        try choose("closeTabsOutsideSelection:", rightClicking: all[2])
        XCTAssertTrue(try tabs().elementsEqual([all[0], all[2], all[3]], by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[0])
    }

    func testCancellingCloseOtherTabsKeepsTheTabOnShow() throws {
        let all = try tabs()
        iTermPreferences.setBool(true, forKey: kPreferenceKeyConfirmClosingMultipleTabs)
        warningResponse = .alertSecondButtonReturn
        try select([1, 2], showing: 0)
        try choose("closeTabsOutsideSelection:", rightClicking: all[1])
        XCTAssertEqual(warningsShown, 1)
        XCTAssertEqual(try tabs().count, 4, "cancelled")
        XCTAssertTrue(try terminal().currentTab() === all[0])
    }

    func testDuplicateWithoutTheTabOnShow() throws {
        try withAdvancedSetting("DuplicatedTabsOpenAdjacentToOriginal", true) {
            let all = try nameTabs()
            try select([1, 2], showing: 0)
            try choose("duplicateSelectedTabs:", rightClicking: all[2])
            XCTAssertEqual(names(try tabs()), ["T0", "T1", "T2", "T1", "T2", "T3"])
        }
    }

    func testPinWithoutTheTabOnShowKeepsItShown() throws {
        let all = try nameTabs()
        try select([2, 3], showing: 0)
        try choose("toggleSelectedTabsPinned:", rightClicking: all[2])
        let now = try tabs()
        XCTAssertEqual(names(now), ["T2", "T3", "T0", "T1"])
        XCTAssertEqual(now.map(\.isPinned), [true, true, false, false])
        XCTAssertTrue(try terminal().currentTab() === all[0])
    }

    func testPinFollowsTheRightClickedTabNotTheTabOnShow() throws {
        let all = try tabs()
        all[0].isPinned = true
        all[1].isPinned = true
        // The tab on show is pinned, the right-clicked one isn't: Pin.
        try select([1, 2], showing: 0)
        XCTAssertTrue(try item(in: try contextMenu(for: all[2]), action: "toggleSelectedTabsPinned:").title.hasPrefix("Pin"))
        // The right-clicked one is pinned: Unpin, whatever the tab on show is.
        XCTAssertTrue(try item(in: try contextMenu(for: all[1]), action: "toggleSelectedTabsPinned:").title.hasPrefix("Unpin"))
    }

    func testTabColorWithoutTheTabOnShow() throws {
        let all = try tabs()
        try select([1, 3], showing: 0)
        let menuItem = try item(in: try contextMenu(for: all[1]), action: "changeTabColorToMenuAction:")
        let colors = try XCTUnwrap(menuItem.view as? ColorsMenuItemView)
        colors.setValue(NSColor.systemRed, forKey: "color")
        _ = try terminal().perform(NSSelectorFromString("changeTabColorToMenuAction:"), with: menuItem)
        XCTAssertEqual(all.map { $0.activeSession?.tabColor != nil }, [false, true, false, true])
    }

    func testArrangementSelectsTheFirstSavedTabWhenTheTabOnShowIsNotSaved() throws {
        let all = try nameTabs()
        try select([1, 3], showing: 0)
        let arrangement = try savedArrangement(rightClicking: all[3])
        XCTAssertEqual(try tabArrangements(arrangement).map { $0["Title Override"] as? String }, ["T1", "T3"])
        XCTAssertEqual(arrangement["Selected Tab Index"] as? Int, 0)
    }

    // MARK: - More of the menu

    func testWithoutASelectionEveryItemActsOnTheClickedTab() throws {
        let clicked = try tabs()[1]
        let menu = try contextMenu(for: clicked)
        for menuItem in menu.items where menuItem.representedObject != nil {
            XCTAssertFalse(menuItem.representedObject is [NSTabViewItem], "\(menuItem.title) acts on several tabs")
            if let item = menuItem.representedObject as? NSTabViewItem {
                XCTAssertTrue(item === clicked.tabViewItem, "\(menuItem.title) acts on another tab")
            }
        }
        for action in ["closeSelectedTabs:", "duplicateSelectedTabs:", "saveSelectedTabsAsWindowArrangement:",
                       "closeTabsOutsideSelection:", "toggleSelectedTabsPinned:", "moveSelectedTabsToNewWindow:"] {
            XCTAssertEqual(items(in: menu, action: action).count, 0, action)
        }
    }

    // A vertical tab bar, which is the only kind with a search field and a
    // sort order. Replaces the fixture's window.
    private func useVerticalTabBar() throws {
        fixture?.close()
        let saved = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        iTermPreferences.setInt(2 /* PSMTab_LeftTab */, forKey: kPreferenceKeyTabPosition)
        addTeardownBlock {
            iTermPreferences.setInt(saved, forKey: kPreferenceKeyTabPosition)
        }
        let fixture = TerminalWindowTestFixture()
        for _ in 0..<3 {
            fixture.addTab()
        }
        self.fixture = fixture
    }

    func testPinAndCloseOtherTabsAreDisabledDuringATabBarSearch() throws {
        try useVerticalTabBar()
        let all = try tabs()
        // Select first: clicking a tab can update the labels the search matches.
        try select([1, 2], showing: 1)
        // The search matches tab labels. Setting them directly, rather than
        // through a title that updates them later, keeps this synchronous.
        for (i, tab) in all.enumerated() {
            try XCTUnwrap(tab.tabViewItem).label = "alpha \(i)"
        }
        // Every tab matches, so the search hides none of them.
        let accessory = try XCTUnwrap(try tabBar().topAccessoryView)
        let field = try XCTUnwrap(accessory.subviews.compactMap { $0 as? NSSearchField }.first)
        field.stringValue = "alpha"
        field.sendAction(field.action, to: field.target)
        XCTAssertTrue(try terminal().isSearchingTabBar(), "precondition")
        XCTAssertEqual(try tabBar().multiSelectedTabViewItems.count, 2, "precondition: the search hid a selected tab")
        let menu = try contextMenu(for: all[2])
        for action in ["toggleSelectedTabsPinned:", "closeTabsOutsideSelection:"] {
            XCTAssertFalse(try validate(try item(in: menu, action: action)), action)
        }
    }

    func testPinIsDisabledInASortedBar() throws {
        try useVerticalTabBar()
        let all = try tabs()
        let orderMenu = try XCTUnwrap(try terminal().tabBarSearchController?.orderMenu)
        let index = orderMenu.indexOfItem(withTag: TabBarOrderMode.workingDirectory.rawValue)
        XCTAssertNotEqual(index, -1, "precondition")
        orderMenu.performActionForItem(at: index)
        XCTAssertTrue(try terminal().tabBarIsSorted(), "precondition")
        try select([1, 2], showing: 1)
        let pin = try item(in: try contextMenu(for: all[2]), action: "toggleSelectedTabsPinned:")
        XCTAssertFalse(try validate(pin))
        _ = try terminal().perform(NSSelectorFromString("toggleSelectedTabsPinned:"), with: pin)
        XCTAssertEqual(all.map(\.isPinned), [false, false, false, false])
    }

    // MARK: - Russian

    // Russian has more plural forms than English: 2 and 3 take one form of
    // “tab”, 5 another.
    func testRussianTitlesUseTheRightPluralForms() throws {
        let path = try XCTUnwrap(Bundle.main.path(forResource: "ru", ofType: "lproj"))
        let bundle = try XCTUnwrap(Bundle(path: path))
        let russian = Locale(identifier: "ru")
        let expected: [(key: String, few: String, many: String)] = [
            ("PseudoTerminal.MoveTabsToNewWindow", "Переместить %ld вкладки в новое окно", "Переместить %ld вкладок в новое окно"),
            ("PseudoTerminal.CloseSelectedTabs", "Закрыть %ld вкладки", "Закрыть %ld вкладок"),
            ("PseudoTerminal.DuplicateSelectedTabs", "Дублировать %ld вкладки", "Дублировать %ld вкладок"),
            ("PseudoTerminal.PinSelectedTabs", "Закрепить %ld вкладки", "Закрепить %ld вкладок"),
            ("PseudoTerminal.UnpinSelectedTabs", "Открепить %ld вкладки", "Открепить %ld вкладок"),
            ("PseudoTerminal.SaveSelectedTabsAsArrangement", "Сохранить %ld вкладки как расположение окон…", "Сохранить %ld вкладок как расположение окон…")]
        for (key, few, many) in expected {
            let format = bundle.localizedString(forKey: key, value: "", table: "Localizable")
            XCTAssertFalse(format.isEmpty || format == key, "\(key) is not translated")
            for (count, form) in [(2, few), (3, few), (5, many)] {
                XCTAssertEqual(String(format: format, locale: russian, count),
                               String(format: form, count),
                               "\(key) for \(count)")
            }
        }
    }

    // MARK: - Tab Color for one tab

    func testTheColorPickerFromAnUnselectedTabColorsOnlyThatTab() throws {
        let all = try tabs()
        try select(1, through: 2)
        let menuItem = try item(in: try contextMenu(for: all[3]), action: "changeTabColorToMenuAction:")
        let target = try XCTUnwrap(PseudoTerminal.colorPickerTarget(for: menuItem))
        XCTAssertEqual(target, .tab(try XCTUnwrap(all[3].tabViewItem)))
        let terminal = try terminal()
        terminal.setColorPickerTarget(target)
        terminal.applyTabColor(.systemRed)
        XCTAssertEqual(all.map { $0.activeSession?.tabColor != nil }, [false, false, false, true])
    }

    // MARK: - Restoring a saved arrangement

    // Opens a window from `arrangement` as Window > Restore Window Arrangement does.
    private func restore(_ arrangement: [AnyHashable: Any]) throws -> PseudoTerminal {
        let restored: PseudoTerminal? = PseudoTerminal(arrangement: arrangement,
                                                       named: nil,
                                                       forceOpeningHotKeyWindow: false)
        let terminal = try XCTUnwrap(restored)
        addTeardownBlock { [weak terminal] in
            terminal?.window?.close()
        }
        iTermController.sharedInstance()?.addTerminalWindow(terminal)
        return terminal
    }

    func testARestoredArrangementOpensTheSelectedTabsInOrderWithTheActiveTabOnShow() throws {
        let all = try nameTabs()
        try group([all[0], all[1]], id: "A")
        try group([all[2], all[3]], id: "B")
        try select(keepingActive: 3, through: 1)
        let restored = try restore(try savedArrangement(rightClicking: all[2]))
        let tabs = restored.tabs() ?? []
        XCTAssertEqual(names(tabs), ["T1", "T2", "T3"])
        XCTAssertEqual(restored.currentTab()?.titleOverride, "T3")
        // Only part of A was saved, all of B.
        XCTAssertEqual(tabs.map { $0.tabGroupID ?? "-" }, ["-", "B", "B"])
    }
}
