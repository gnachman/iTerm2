//
//  TabBarOrderWindowTests.swift
//  ModernTests
//
//  The order control under a vertical tab bar's search field, in a real
//  window: Status and Working Directory change only how the bar shows tabs,
//  never the window's order.
//

import XCTest
@testable import iTerm2SharedARC

final class TabBarOrderWindowTests: XCTestCase {
    private var savedTabPosition: Int32 = 0
    private var savedShowStatus = false
    private var savedPriorities = [StatusPriorityEntry]()
    private var fixture: TerminalWindowTestFixture!
    private var otherFixture: TerminalWindowTestFixture?

    override func setUp() {
        super.setUp()
        savedTabPosition = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        iTermPreferences.setInt(2 /* PSMTab_LeftTab */, forKey: kPreferenceKeyTabPosition)
        savedShowStatus = iTermUserDefaults.showSessionStatusInTabSubtitle
        iTermUserDefaults.showSessionStatusInTabSubtitle = true
        _ = SessionStatusController.instance
        // Known priorities, so “Waiting” is the most urgent.
        savedPriorities = StatusPrioritySettings.shared.entries
        StatusPrioritySettings.shared.restoreEntries(["wait", "done", "error", "work", "idle"].map {
            StatusPriorityEntry(pattern: $0)
        })
        fixture = TerminalWindowTestFixture()
        if let bar = try? tabBar {
            bar.pointerIsHoldingTabsForTesting = NSNumber(value: false)
        }
    }

    override func tearDown() {
        for session in fixture.terminal.allSessions() ?? [] {
            session.clearTabStatus()
        }
        otherFixture?.close()
        otherFixture = nil
        fixture.close()
        fixture = nil
        iTermPreferences.setInt(savedTabPosition, forKey: kPreferenceKeyTabPosition)
        iTermUserDefaults.showSessionStatusInTabSubtitle = savedShowStatus
        StatusPrioritySettings.shared.restoreEntries(savedPriorities)
        super.tearDown()
    }

    private func waitUntil(_ description: String,
                           file: StaticString = #filePath,
                           line: UInt = #line,
                           _ condition: () -> Bool) {
        runMainRunLoop(until: description, file: file, line: line, condition)
    }

    private func findTabBar(in view: NSView) -> PSMTabBarControl? {
        if let bar = view as? PSMTabBarControl {
            return bar
        }
        for subview in view.subviews {
            if let bar = findTabBar(in: subview) {
                return bar
            }
        }
        return nil
    }

    private var tabBar: PSMTabBarControl {
        get throws {
            return try XCTUnwrap(findTabBar(in: try XCTUnwrap(fixture.window.contentView?.superview)))
        }
    }

    private func orderButton() throws -> NSButton {
        fixture.window.contentView?.layoutSubtreeIfNeeded()
        let accessory = try XCTUnwrap(try tabBar.topAccessoryView)
        return try XCTUnwrap(accessory.subviews.first { $0 is NSButton && !($0 is NSSearchField) } as? NSButton)
    }

    private var orderMenu: NSMenu {
        get throws {
            return try XCTUnwrap(fixture.terminal.tabBarSearchController?.orderMenu)
        }
    }

    // The order the menu shows as chosen.
    private func checkedOrder() throws -> Int? {
        return try orderMenu.items.first { $0.state == .on }?.tag
    }

    private func searchField() throws -> NSSearchField {
        fixture.window.contentView?.layoutSubtreeIfNeeded()
        let accessory = try XCTUnwrap(try tabBar.topAccessoryView)
        return try XCTUnwrap(accessory.subviews.compactMap { $0 as? NSSearchField }.first)
    }

    private func pick(_ mode: TabBarOrderMode) throws {
        let menu = try orderMenu
        let index = menu.indexOfItem(withTag: mode.rawValue)
        XCTAssertNotEqual(index, -1)
        menu.performActionForItem(at: index)
    }

    // Tabs titled a, b, c, d.
    private func makeTabs(_ count: Int = 4) throws -> [PTYTab] {
        for _ in 1..<count {
            _ = fixture.addTab()
        }
        let tabs = try XCTUnwrap(fixture.terminal.tabs())
        let titles = ["a", "b", "c", "d", "e"].prefix(count)
        for (tab, title) in zip(tabs, titles) {
            tab.titleOverride = title
        }
        waitUntil("titles shown") {
            zip(tabs, titles).allSatisfy { $0.tabViewItem?.label.hasPrefix($1) == true }
        }
        return tabs
    }

    private func setStatus(_ text: String, on tab: PTYTab) {
        let update = VT100TabStatusUpdate()
        update.statusPresence = .set
        update.status = text
        update.indicatorPresence = .set
        update.indicator = iTermSRGBColor(r: 0, g: 0, b: 1)
        tab.activeSession.screenSetTabStatus(update)
    }

    private func setDirectory(_ path: String, on tab: PTYTab) {
        tab.activeSession.genericScope.setValue(path, forVariableNamed: iTermVariableKeySessionPath)
    }

    // What the bar shows, top to bottom: tabs by their index in `tabs`, and
    // section headings by name in brackets. Hidden tabs are left out.
    private func shown(_ tabs: [PTYTab]) throws -> [String] {
        let cells = try tabBar.cells() as? [PSMTabBarCell] ?? []
        return try cells.compactMap { cell -> String? in
            if cell.isTabGroupChip {
                let group = try tabBar.tabGroupDataSource?.tabGroup(withIdentifier: cell.tabGroupIdentifier ?? "")
                return "[\(group?.name ?? "?")]"
            }
            if cell.isCollapsedHidden {
                return nil
            }
            let index = tabs.firstIndex { $0.tabViewItem === cell.representedObject as? NSTabViewItem }
            return index.map(String.init) ?? "?"
        }
    }

    private func windowOrder(_ tabs: [PTYTab]) throws -> [Int] {
        let current = try XCTUnwrap(fixture.terminal.tabs())
        return try current.map { tab in try XCTUnwrap(tabs.firstIndex { $0 === tab }) }
    }

    // MARK: - The control

    func testTheBarHasAnOrderButtonBesideTheSearchField() throws {
        let button = try orderButton()
        let field = try searchField()
        XCTAssertEqual(try orderMenu.items.map(\.tag),
                       [TabBarOrderMode.manual, .status, .workingDirectory].map(\.rawValue))
        XCTAssertEqual(try checkedOrder(), TabBarOrderMode.manual.rawValue)
        XCTAssertGreaterThanOrEqual(button.frame.minX, field.frame.maxX, "after the field")
        XCTAssertGreaterThanOrEqual(try tabBar.insets.top, TabBarSearchController.bandHeight)
    }

    // So it's clear the bar isn't in the usual order.
    func testTheOrderButtonIsTintedWhileSorted() throws {
        _ = try makeTabs(2)
        try pick(.status)
        XCTAssertEqual(try orderButton().contentTintColor, .controlAccentColor)
        XCTAssertEqual(try checkedOrder(), TabBarOrderMode.status.rawValue)
        try pick(.manual)
        XCTAssertEqual(try orderButton().contentTintColor, .secondaryLabelColor)
    }

    // MARK: - Status

    func testStatusSortsByPriorityAndLeavesTheWindowsOrder() throws {
        let tabs = try makeTabs()
        setStatus("Working", on: tabs[0])
        setStatus("Waiting", on: tabs[2])
        setStatus("Done", on: tabs[3])
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "2", "[Done]", "3", "[Working]", "0", "[No Status]", "1"])
        XCTAssertEqual(try windowOrder(tabs), [0, 1, 2, 3])

        try pick(.manual)
        XCTAssertEqual(try shown(tabs), ["0", "1", "2", "3"])
    }

    func testAStatusChangeResorts() throws {
        let tabs = try makeTabs(3)
        setStatus("Working", on: tabs[0])
        setStatus("Working", on: tabs[1])
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[Working]", "0", "1", "[No Status]", "2"])
        setStatus("Waiting", on: tabs[1])
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "1", "[Working]", "0", "[No Status]", "2"])
        // Where they're drawn, not only the order of the cells.
        XCTAssertEqual(try drawnTopToBottom(tabs), ["1", "0", "2"])
    }

    // Tabs by their index in `tabs`, sorted by where the bar draws them.
    private func drawnTopToBottom(_ tabs: [PTYTab]) throws -> [String] {
        let cells = (try tabBar.cells() as? [PSMTabBarCell] ?? []).filter {
            !$0.isTabGroupChip && !$0.isCollapsedHidden
        }
        return cells.sorted { $0.frame.minY < $1.frame.minY }.compactMap { cell in
            tabs.firstIndex { $0.tabViewItem === cell.representedObject as? NSTabViewItem }.map(String.init)
        }
    }

    func testSnoozedTabsGoLast() throws {
        let tabs = try makeTabs(3)
        setStatus("Waiting", on: tabs[0])
        setStatus("Working", on: tabs[1])
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "0", "[Working]", "1", "[No Status]", "2"])
        SessionStatusController.instance.setSnoozed(true, sessionIDs: [tabs[0].activeSession.guid])
        XCTAssertEqual(try shown(tabs), ["[Working]", "1", "[No Status]", "2", "[Snoozed]", "0"])
    }

    // Nothing moves under the pointer; changes wait for it to leave.
    func testNothingMovesUnderThePointer() throws {
        let saved = TabBarOrderController.selectionHoldDuration
        TabBarOrderController.selectionHoldDuration = 3600
        defer { TabBarOrderController.selectionHoldDuration = saved }
        let tabs = try makeTabs(4)
        try pick(.status)
        let bar = try tabBar
        bar.pointerIsHoldingTabsForTesting = NSNumber(value: true)
        setStatus("Waiting", on: tabs[2])
        XCTAssertEqual(try shown(tabs), ["[No Status]", "0", "1", "2", "3"], "waits for the pointer")
        // Anything else refreshing the bar keeps the places too.
        fixture.terminal.updateTabColors()
        XCTAssertEqual(try shown(tabs), ["[No Status]", "0", "1", "2", "3"])
        // Next Tab goes by what the bar shows: 2 follows 1 there, but 3
        // would follow it in the new order.
        fixture.terminal.tabView().selectTabViewItem(tabs[1].tabViewItem)
        fixture.terminal.nextTab(nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[2])

        bar.pointerIsHoldingTabsForTesting = NSNumber(value: false)
        bar.delegate?.tabViewPointerDidReleaseTabBar?(fixture.terminal.tabView())
        XCTAssertEqual(try shown(tabs), ["[No Status]", "0", "1", "2", "3"],
                       "the selections still hold it")
        try orderController.releaseSelectionHold()
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "2", "[No Status]", "0", "1", "3"])
    }

    // A tab dragged out of the bar, or out of another window's, leaves the
    // pointer elsewhere, but the bar still holds the drag's slots, so
    // nothing moves until the drag ends.
    func testNothingMovesDuringATabDrag() throws {
        let tabs = try makeTabs(4)
        try pick(.status)
        let assistant = try XCTUnwrap(PSMTabDragAssistant.shared())
        assistant.setIsDragging(true)
        defer { assistant.setIsDragging(false) }
        setStatus("Waiting", on: tabs[2])
        XCTAssertEqual(try shown(tabs), ["[No Status]", "0", "1", "2", "3"], "waits for the drag")
        fixture.terminal.updateTabColors()
        XCTAssertEqual(try shown(tabs), ["[No Status]", "0", "1", "2", "3"])

        assistant.setIsDragging(false)
        NotificationCenter.default.post(name: NSNotification.Name.PSMTabDragDidEnd, object: nil)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "2", "[No Status]", "0", "1", "3"])
    }

    // A pointer resting over the bar stops holding tabs, and what waited for
    // it is applied without the pointer leaving.
    func testChangesApplyWhenThePointerRestsOverTheBar() throws {
        let tabs = try makeTabs(4)
        try pick(.status)
        let bar = try tabBar
        var now: TimeInterval = 1000
        bar.pointerIsHoldingTabsForTesting = nil
        bar.pointerIsInsideForTesting = NSNumber(value: true)
        bar.pressedMouseButtonsForTesting = NSNumber(value: 0)
        bar.pointerClockForTesting = { now }
        bar.pointerIdleTimerSchedulerForTesting = { _ in }
        defer {
            bar.pointerIsInsideForTesting = nil
            bar.pressedMouseButtonsForTesting = nil
            bar.pointerClockForTesting = nil
            bar.pointerIdleTimerSchedulerForTesting = nil
            bar.pointerIsHoldingTabsForTesting = NSNumber(value: false)
        }

        bar.pointerDidMove()
        setStatus("Waiting", on: tabs[2])
        XCTAssertEqual(try shown(tabs), ["[No Status]", "0", "1", "2", "3"], "waits while the pointer moves")

        now += PSMTabBarPointerHoldInterval
        bar.pointerIdleTimerDidFire()
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "2", "[No Status]", "0", "1", "3"])
    }

    // MARK: - Working Directory

    func testWorkingDirectoryShowsASectionForEachDirectory() throws {
        let tabs = try makeTabs()
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        setDirectory("/tmp/one", on: tabs[2])
        setDirectory("/tmp/two", on: tabs[3])
        try pick(.workingDirectory)
        XCTAssertEqual(try shown(tabs), ["[one]", "0", "2", "[two]", "1", "3"])
        XCTAssertEqual(try windowOrder(tabs), [0, 1, 2, 3])
    }

    // A restored session without shell integration has no path variable,
    // but its directory is known.
    func testATabWithNoPathVariableGoesUnderItsLastKnownDirectory() throws {
        let tabs = try makeTabs(2)
        setDirectory("/tmp/one", on: tabs[1])
        // The tracker learns the directory, as from a restored arrangement,
        // but the variable doesn't have it.
        tabs[0].activeSession.screenLogWorkingDirectory(onAbsoluteLine: 0,
                                                        remoteHost: nil,
                                                        withDirectory: "/tmp/two",
                                                        pushType: .strongPush,
                                                        locality: .unverified,
                                                        accepted: true)
        tabs[0].activeSession.genericScope.setValue(nil, forVariableNamed: iTermVariableKeySessionPath)
        XCTAssertNil(tabs[0].activeSession.genericScope.value(forVariableName: iTermVariableKeySessionPath))
        try pick(.workingDirectory)
        waitUntil("placed under a directory") {
            let shown = (try? self.shown(tabs)) ?? []
            return shown == ["[one]", "1", "[two]", "0"]
        }
    }

    func testASectionHeadingShowsTheFullPathAsItsToolTip() throws {
        let tabs = try makeTabs(2)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/one", on: tabs[1])
        try pick(.workingDirectory)
        let chip = try XCTUnwrap((try tabBar.cells() as? [PSMTabBarCell])?.first { $0.isTabGroupChip })
        let group = try XCTUnwrap(try tabBar.tabGroupDataSource?.tabGroup(withIdentifier: chip.tabGroupIdentifier ?? ""))
        XCTAssertEqual(group.toolTip, "/tmp/one")
    }

    // A heading is a quiet line of text, not a group: the styles don't
    // decorate it, and it says where the directory is.
    func testSectionHeadingsAreNotDecoratedAsGroups() throws {
        let tabs = try makeTabs(2)
        setDirectory(NSHomeDirectory() + "/git/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        try pick(.workingDirectory)
        let bar = try tabBar
        let chips = (try bar.cells() as? [PSMTabBarCell] ?? []).filter { $0.isTabGroupChip }
        XCTAssertEqual(chips.count, 2)
        let groups = try chips.map { try XCTUnwrap(bar.tabGroupDataSource?.tabGroup(withIdentifier: $0.tabGroupIdentifier ?? "")) }
        XCTAssertEqual(groups.map { $0.isSectionHeading }, [true, true])
        XCTAssertEqual(groups.map { $0.detail }, ["/tmp/", "~/git/"])
        var decorated = [String]()
        bar.enumerateTabGroupRuns(rectForCell: nil) { _, _, _, gid in
            decorated.append(gid)
        }
        XCTAssertEqual(decorated, [])
        XCTAssertTrue(bar.hasSectionHeadings)

        try pick(.manual)
        XCTAssertFalse(bar.hasSectionHeadings)
    }

    // A heading is one short line, much shorter than a tab, so it reads as
    // a label for the tabs under it rather than an empty row.
    func testSectionHeadingsAreAsTallAsOneLineOfText() throws {
        let tabs = try makeTabs(2)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        try pick(.workingDirectory)
        let bar = try tabBar
        bar.layoutSubtreeIfNeeded()
        let cells = try bar.cells() as? [PSMTabBarCell] ?? []
        // The room a cell takes is from its top to the next cell's.
        func room(_ i: Int) -> CGFloat {
            return cells[i + 1].frame.minY - cells[i].frame.minY
        }
        let chipIndexes = cells.indices.filter { cells[$0].isTabGroupChip }
        guard chipIndexes == [0, 2], cells.count == 4 else {
            XCTFail("Expected a heading over each tab, got chips at \(chipIndexes) of \(cells.count) cells")
            return
        }
        for i in chipIndexes {
            XCTAssertEqual(room(i), bar.sectionHeadingHeight)
        }
        XCTAssertLessThan(bar.sectionHeadingHeight, room(1))
    }

    // A heading's text is as big as the tab titles under it.
    func testSectionHeadingsAreAsBigAsTabTitles() throws {
        let tabs = try makeTabs(2)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        try pick(.workingDirectory)
        let bar = try tabBar
        XCTAssertEqual(bar.sectionHeadingFontSize, try XCTUnwrap(bar.style.fontSize))
    }

    // Tabs under a heading are indented, so the heading reads as their
    // parent. Tabs that aren't in a section aren't.
    func testTabsUnderAHeadingAreIndented() throws {
        let tabs = try makeTabs(2)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        let bar = try tabBar
        func tabFrames() -> [NSRect] {
            bar.layoutSubtreeIfNeeded()
            let cells = (try? bar.cells() as? [PSMTabBarCell]) ?? []
            return cells.filter { !$0.isTabGroupChip }.map(\.frame)
        }
        let manual = tabFrames()
        let unindented = try XCTUnwrap(manual.first?.minX)
        XCTAssertEqual(manual.map(\.minX), [unindented, unindented])

        try pick(.workingDirectory)
        let sorted = tabFrames()
        XCTAssertGreaterThan(bar.sectionTabIndent, 0)
        let indented = unindented + bar.sectionTabIndent
        XCTAssertEqual(sorted.map(\.minX), [indented, indented])
        XCTAssertEqual(sorted.map(\.maxX), manual.map(\.maxX), "the right edge stays put")

        try pick(.manual)
        XCTAssertEqual(tabFrames().map(\.minX), [unindented, unindented])
    }

    // The strip beside an indented tab looks like part of its row, so a
    // click there goes to the tab.
    func testAClickBesideAnIndentedTabHitsIt() throws {
        let tabs = try makeTabs(2)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/one", on: tabs[1])
        try pick(.workingDirectory)
        let bar = try tabBar
        bar.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap((try bar.cells() as? [PSMTabBarCell])?.first { !$0.isTabGroupChip })
        let point = NSPoint(x: cell.frame.minX - bar.sectionTabIndent / 2, y: cell.frame.midY)
        XCTAssertTrue(bar.cell(for: point, cellFrame: nil) as? PSMTabBarCell === cell)
    }

    // Also when tabs are selected on mouse-up, which checks the click ended
    // where it started.
    func testAClickBesideAnIndentedTabSelectsItOnMouseUp() throws {
        let tabs = try makeTabs(2)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/one", on: tabs[1])
        try pick(.workingDirectory)
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        let bar = try tabBar
        let saved = bar.selectsTabsOnMouseDown
        bar.selectsTabsOnMouseDown = false
        defer { bar.selectsTabsOnMouseDown = saved }
        bar.layoutSubtreeIfNeeded()
        let cell = try XCTUnwrap((try bar.cells() as? [PSMTabBarCell])?.first {
            $0.representedObject as? NSTabViewItem === tabs[1].tabViewItem
        })
        let point = bar.convert(NSPoint(x: cell.frame.minX - bar.sectionTabIndent / 2, y: cell.frame.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            return NSEvent.mouseEvent(with: type,
                                      location: point,
                                      modifierFlags: [],
                                      timestamp: 0,
                                      windowNumber: fixture.window.windowNumber,
                                      context: nil,
                                      eventNumber: 0,
                                      clickCount: 1,
                                      pressure: 1)!
        }
        bar.mouseDown(with: event(.leftMouseDown))
        bar.mouseUp(with: event(.leftMouseUp))
        XCTAssertTrue(fixture.terminal.tabView().selectedTabViewItem === tabs[1].tabViewItem)
    }

    // Tahoe's selected tab is a rounded pill that would cover a guide line at
    // its edge, so its tabs sit a little to the right of the line. A style
    // whose tabs are flat fills keeps the line at the tab's edge.
    func testTahoeTabsLeaveRoomForTheGuide() throws {
        guard #available(macOS 26, *) else {
            throw XCTSkip("Tahoe style needs macOS 26")
        }
        let bar = PSMTabBarControl(frame: NSRect(x: 0, y: 0, width: 200, height: 300))
        bar.style = PSMYosemiteTabStyle()
        XCTAssertEqual(bar.sectionTabIndent, bar.sectionGuideOffset)
        bar.style = PSMTahoeDarkTabStyle()
        XCTAssertGreaterThanOrEqual(bar.sectionTabIndent - bar.sectionGuideOffset, 4)
    }

    // A section coming or going slides the rows into place. The slide keeps
    // headings where they belong and tabs under them indented.
    func testRowsKeepTheirIndentWhileSliding() throws {
        let tabs = try makeTabs(2)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/one", on: tabs[1])
        try pick(.workingDirectory)
        let bar = try tabBar
        bar.layoutSubtreeIfNeeded()
        func chipsAndTabs() -> (chips: [CGFloat], tabs: [CGFloat]) {
            let cells = (try? bar.cells() as? [PSMTabBarCell]) ?? []
            return (cells.filter { $0.isTabGroupChip }.map(\.frame.minX),
                    cells.filter { !$0.isTabGroupChip }.map(\.frame.minX))
        }
        let settled = chipsAndTabs()
        let headingX = try XCTUnwrap(settled.chips.first)
        let tabX = try XCTUnwrap(settled.tabs.first)
        XCTAssertEqual(tabX, headingX + bar.sectionTabIndent, "precondition")

        // A new section appears without the window settling the bar.
        setDirectory("/tmp/two", on: tabs[1])
        fixture.terminal.updateTabColors()
        XCTAssertTrue(bar.collapseAnimating, "precondition: sliding")
        let sliding = chipsAndTabs()
        XCTAssertEqual(sliding.chips.count, 2)
        XCTAssertEqual(sliding.chips, sliding.chips.map { _ in headingX })
        XCTAssertEqual(sliding.tabs, sliding.tabs.map { _ in tabX })
    }

    func testMoveTabStaysInItsSection() throws {
        let tabs = try makeTabs()
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        setDirectory("/tmp/one", on: tabs[2])
        setDirectory("/tmp/two", on: tabs[3])
        try pick(.workingDirectory)
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        fixture.terminal.moveTabRight(nil)
        XCTAssertEqual(try shown(tabs), ["[one]", "2", "0", "[two]", "1", "3"])
        XCTAssertEqual(try windowOrder(tabs), [2, 1, 0, 3], "trades places with 2 in the window too")
        // At the end of its section it wraps around.
        fixture.terminal.moveTabRight(nil)
        XCTAssertEqual(try shown(tabs), ["[one]", "0", "2", "[two]", "1", "3"])
    }

    func testNextTabGoesInTheOrderTheBarShows() throws {
        let tabs = try makeTabs(3)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        setDirectory("/tmp/one", on: tabs[2])
        try pick(.workingDirectory)
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        fixture.terminal.nextTab(nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[2])
        fixture.terminal.nextTab(nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[1])
        fixture.terminal.previousTab(nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[2])
    }

    // Each tab's number, by its index in `tabs`.
    private func numbers(_ tabs: [PTYTab]) -> [Int32] {
        return tabs.map { $0.tabNumber() }
    }

    // The tabs the modifier+digit shortcuts select, in digit order, by their
    // index in `tabs`.
    private func shortcutOrder(_ tabs: [PTYTab]) throws -> [Int] {
        return try fixture.terminal.tabsInShortcutOrder().map { tab in
            try XCTUnwrap(tabs.firstIndex { $0 === tab })
        }
    }

    func testTabNumbersFollowTheOrderTheBarShows() throws {
        let tabs = try makeTabs(3)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        setDirectory("/tmp/one", on: tabs[2])
        try pick(.workingDirectory)
        XCTAssertEqual(try shown(tabs), ["[one]", "0", "2", "[two]", "1"])
        XCTAssertEqual(numbers(tabs), [1, 3, 2])
        XCTAssertEqual(try shortcutOrder(tabs), [0, 2, 1])
        XCTAssertEqual(try windowOrder(tabs), [0, 1, 2], "the window's order is unchanged")

        try pick(.manual)
        XCTAssertEqual(numbers(tabs), [1, 2, 3])
        XCTAssertEqual(try shortcutOrder(tabs), [0, 1, 2])
    }

    // A directory change shows when a poll notices it. Until then, numbers
    // and shortcuts go by what the bar shows, not by the new directories.
    func testTabNumbersFollowTheBarUntilItResorts() throws {
        let tabs = try makeTabs(3)
        setDirectory("/tmp/a", on: tabs[0])
        setDirectory("/tmp/b", on: tabs[1])
        setDirectory("/tmp/a", on: tabs[2])
        try pick(.workingDirectory)
        XCTAssertEqual(try shown(tabs), ["[a]", "0", "2", "[b]", "1"])

        setDirectory("/tmp/b", on: tabs[2])
        XCTAssertEqual(try shown(tabs), ["[a]", "0", "2", "[b]", "1"], "not re-sorted until a poll")
        // As a coalesced renumbering might, before the poll.
        fixture.terminal.assignTabObjectCounts()
        XCTAssertEqual(numbers(tabs), [1, 3, 2])
        XCTAssertEqual(try shortcutOrder(tabs), [0, 2, 1])

        waitUntil("re-sorted by the poll") {
            ((try? self.shown(tabs)) ?? []) == ["[a]", "0", "[b]", "1", "2"]
        }
        XCTAssertEqual(numbers(tabs), [1, 2, 3])
        XCTAssertEqual(try shortcutOrder(tabs), [0, 1, 2])
    }

    // Closing a tab clears its status before the tab goes away. The tab
    // chosen next is the one below it where the bar showed it, not where
    // that cleared status would sort it.
    func testClosingATabSelectsTheOneBelowItInTheBar() throws {
        try XCTSkipIf(iTermAdvancedSettingsModel.moveLeftAfterClosingTab(), "expects the tab below to be chosen")
        let tabs = try makeTabs()
        setStatus("Working", on: tabs[0])
        setStatus("Waiting", on: tabs[1])
        setStatus("Working", on: tabs[2])
        setStatus("Done", on: tabs[3])
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "1", "[Done]", "3", "[Working]", "0", "2"])
        fixture.terminal.tabView().selectTabViewItem(tabs[3].tabViewItem)
        fixture.terminal.close(tabs[3])
        let selected = tabs.firstIndex { $0 === fixture.terminal.currentTab() }
        XCTAssertEqual(selected, 0, "the tab below it in the bar")
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "1", "[Working]", "0", "2"])
    }

    // A swipe goes in the order the bar shows, like Next Tab.
    func testSwipingGoesInTheOrderTheBarShows() throws {
        let tabs = try makeTabs(3)
        setStatus("Waiting", on: tabs[2])
        try pick(.status)
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        let handler = try XCTUnwrap((fixture.terminal as AnyObject) as? iTermSwipeHandler)
        let params = handler.swipeHandlerParameters()
        XCTAssertEqual(params.count, 3)
        XCTAssertEqual(params.currentIndex, 1, "tab 0 is second in the bar")
        let session = handler.swipeHandlerBeginSession(atOffset: 0, identifier: "test" as NSString)
        handler.swipeHandlerEndSession(session, at: 0)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[2], "the first tab the bar shows")
    }

    // MARK: - Groups, search, drags

    func testGroupsAreNotShownInASortedOrder() throws {
        let tabs = try makeTabs(3)
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        for tab in tabs[1...] {
            tab.tabGroupID = "G"
            tab.tabGroupCollapsed = true
        }
        fixture.terminal.updateTabColors()
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[No Status]", "0", "1", "2"], "no group chip, nothing collapsed")
        XCTAssertEqual(tabs[1].tabGroupID, "G", "the group is unchanged")
        try pick(.manual)
        let cells = try tabBar.cells() as? [PSMTabBarCell] ?? []
        XCTAssertEqual(cells.filter(\.isTabGroupChip).count, 1, "the group is back")
        XCTAssertTrue(cells.filter { !$0.isTabGroupChip }.dropFirst().allSatisfy(\.isCollapsedHidden),
                      "still collapsed")
    }

    func testSearchingASortedBarHidesTabsThatDontMatch() throws {
        let tabs = try makeTabs(3)
        setStatus("Waiting", on: tabs[2])
        try pick(.status)
        let field = try searchField()
        field.stringValue = "b"
        field.sendAction(field.action, to: field.target)
        XCTAssertEqual(try shown(tabs), ["[No Status]", "1"])
        field.stringValue = ""
        field.sendAction(field.action, to: field.target)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "2", "[No Status]", "0", "1"])
    }

    // A section with no match goes away, as a group does.
    func testSearchingByDirectoryHidesSectionsWithoutMatches() throws {
        let tabs = try makeTabs()
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        setDirectory("/tmp/one", on: tabs[2])
        setDirectory("/tmp/two", on: tabs[3])
        try pick(.workingDirectory)
        let field = try searchField()
        field.stringValue = "b"
        field.sendAction(field.action, to: field.target)
        XCTAssertEqual(try shown(tabs), ["[two]", "1"])
    }

    // A section with a match keeps its hidden tabs, so its heading shows
    // once even when a hidden tab is between two matches.
    func testASectionWithAHiddenTabBetweenMatchesHasOneHeading() throws {
        let tabs = try makeTabs(3)
        tabs[0].titleOverride = "match one"
        tabs[2].titleOverride = "match two"
        waitUntil("titles shown") {
            tabs[0].tabViewItem?.label.hasPrefix("match one") == true &&
            tabs[2].tabViewItem?.label.hasPrefix("match two") == true
        }
        for tab in tabs {
            setDirectory("/tmp/one", on: tab)
        }
        try pick(.workingDirectory)
        let field = try searchField()
        field.stringValue = "match"
        field.sendAction(field.action, to: field.target)
        XCTAssertEqual(try shown(tabs), ["[one]", "0", "2"])
    }

    // Close Tabs Below closes the tabs after it in the window, which a sorted
    // bar may show above it.
    func testCloseTabsBelowIsDisabledInASortedBar() throws {
        let tabs = try makeTabs(3)
        let item = NSMenuItem(title: "", action: NSSelectorFromString("closeTabsToTheRight:"), keyEquivalent: "")
        item.representedObject = tabs[0].tabViewItem
        // Not visible to Swift.
        func validate() -> Bool {
            typealias Validate = @convention(c) (AnyObject, Selector, NSMenuItem) -> Bool
            let selector = NSSelectorFromString("validateMenuItem:")
            return unsafeBitCast(fixture.terminal.method(for: selector), to: Validate.self)(fixture.terminal, selector, item)
        }
        XCTAssertTrue(validate(), "precondition")
        try pick(.status)
        XCTAssertFalse(validate())
        fixture.terminal.perform(NSSelectorFromString("closeTabsToTheRight:"), with: item)
        XCTAssertEqual(fixture.terminal.tabs()?.count, 3)
    }

    // Pinning acts on the tab's whole group, which a sorted bar doesn't show,
    // so its tabs would jump to the top for no visible reason.
    func testPinningIsDisabledInASortedBar() throws {
        let tabs = try makeTabs(3)
        for tab in tabs[1...] {
            tab.tabGroupID = "G"
        }
        fixture.terminal.updateTabColors()
        try pick(.status)
        fixture.terminal.tabView().selectTabViewItem(tabs[1].tabViewItem)
        fixture.terminal.togglePinTab(nil)
        XCTAssertFalse(tabs[1].isPinned)
        XCTAssertFalse(tabs[2].isPinned)
    }

    // A tab can leave a sorted bar for another window, as it can leave a
    // searched one, but not be reordered in it: where it was dropped among
    // tabs shown out of the window's order would mean nothing.
    func testATabCanBeDraggedOutOfASortedBarButNotWithinIt() throws {
        let tabs = try makeTabs(2)
        let bar = try tabBar
        let delegate = try XCTUnwrap(bar.delegate)
        try pick(.status)
        XCTAssertTrue(fixture.terminal.tabBarIsSorted(), "precondition")
        XCTAssertEqual(delegate.tabView?(fixture.terminal.tabView(), shouldDrag: tabs[0].tabViewItem, fromTabBar: bar), true)
        XCTAssertEqual(delegate.tabView?(fixture.terminal.tabView(), shouldDrop: tabs[0].tabViewItem, inTabBar: bar, moveSourceWindow: nil), false)
    }

    func testSelectedTabsCanBeDraggedTogetherOutOfASortedBar() throws {
        let tabs = try makeTabs(3)
        try pick(.status)
        XCTAssertTrue(fixture.terminal.tabView(fixture.terminal.tabView(),
                                               shouldDragTabViewItems: tabs[1...].compactMap(\.tabViewItem),
                                               fromTabBar: try tabBar))
    }

    // MARK: - Dropping in a sorted bar

    /// Another window with a vertical bar, sorted by status, holding
    /// `count` tabs.
    /// With `groups`, the bar has no grouping but sorts by name, so it shows
    /// the window's tab groups; `groups` gives each tab's group.
    private func makeSortedWindow(tabs count: Int = 2,
                                  groups: [String?]? = nil) throws -> (TerminalWindowTestFixture, [PTYTab]) {
        let other = TerminalWindowTestFixture()
        otherFixture = other
        for _ in 1..<count {
            _ = other.addTab()
        }
        other.terminal.tabBarControl()?.pointerIsHoldingTabsForTesting = NSNumber(value: false)
        let controller = try XCTUnwrap(other.terminal.tabBarSearchController)
        if let groups {
            for (tab, group) in zip(other.terminal.tabs() ?? [], groups) {
                tab.tabGroupID = group
            }
            other.terminal.updateTabColors()
            let menu = try XCTUnwrap(controller.sortMenu)
            menu.performActionForItem(at: menu.indexOfItem(withTag: TabBarSortMode.name.rawValue))
            XCTAssertFalse(other.terminal.tabBarHidesTabGroups(), "precondition")
        } else {
            let menu = try XCTUnwrap(controller.orderMenu)
            menu.performActionForItem(at: menu.indexOfItem(withTag: TabBarOrderMode.status.rawValue))
        }
        XCTAssertTrue(other.terminal.tabBarIsSorted(), "precondition")
        return (other, other.terminal.tabs() ?? [])
    }

    /// The section heading a tab bar shows first, which the drag would
    /// report as the group a tab dropped under it joins.
    private func firstSection(in bar: PSMTabBarControl) throws -> String {
        let cells = bar.cells() as? [PSMTabBarCell] ?? []
        return try XCTUnwrap(cells.first(where: \.isTabGroupChip)?.tabGroupIdentifier)
    }

    func testATabFromAnotherWindowCanBeDroppedInASortedBar() throws {
        let tabs = try makeTabs(2)
        let (other, _) = try makeSortedWindow()
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        XCTAssertTrue(fixture.terminal.tabView(fixture.terminal.tabView(),
                                               shouldDrop: tabs[0].tabViewItem,
                                               inTabBar: otherBar,
                                               moveSourceWindow: nil))
    }

    // The bar shows it in its section, wherever it was dropped, so in the
    // window it goes last, as a new tab would. Its group isn't in that
    // window, and a section heading isn't a group to join.
    func testATabDroppedInASortedBarGoesLastAndJoinsNoGroup() throws {
        let tabs = try makeTabs(3)
        tabs[1].tabGroupID = "G"
        tabs[2].tabGroupID = "G"
        fixture.terminal.updateTabColors()
        let (other, otherTabs) = try makeSortedWindow()
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        let section = try firstSection(in: otherBar)
        // What the drag assistant does before telling the source's delegate:
        // the tab moves to the slot it was dropped in, here the first.
        let item = try XCTUnwrap(tabs[1].tabViewItem)
        fixture.terminal.tabView().removeTabViewItem(item)
        other.terminal.insert(tabs[1], at: 0)
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 didDrop: item,
                                 inTabBar: otherBar,
                                 joiningGroupWithID: section)

        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual(otherTabs + [tabs[1]], by: ===))
        XCTAssertNil(tabs[1].tabGroupID)
        XCTAssertTrue(other.terminal.tabBarIsSorted(), "still sorted")
        XCTAssertTrue((fixture.terminal.tabs() ?? []).elementsEqual([tabs[0], tabs[2]], by: ===))
        XCTAssertEqual(tabs[2].tabGroupID, "G")
    }

    func testSelectedTabsDroppedInASortedBarGoLastAndJoinNoGroup() throws {
        let tabs = try makeTabs(4)
        try pick(.status)
        let (other, otherTabs) = try makeSortedWindow()
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 dropTabViewItems: [tabs[1], tabs[3]].compactMap(\.tabViewItem),
                                 inTabBar: otherBar,
                                 beforeTabViewItem: otherTabs[0].tabViewItem,
                                 joiningGroupWithID: try firstSection(in: otherBar))

        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual(otherTabs + [tabs[1], tabs[3]], by: ===))
        XCTAssertNil(tabs[1].tabGroupID)
        XCTAssertNil(tabs[3].tabGroupID)
        XCTAssertTrue((fixture.terminal.tabs() ?? []).elementsEqual([tabs[0], tabs[2]], by: ===))
    }

    // As in any bar, tabs keep their group when the whole group moves.
    func testSelectedTabsThatAreAWholeGroupKeepItInASortedBar() throws {
        let tabs = try makeTabs(4)
        tabs[1].tabGroupID = "G"
        tabs[3].tabGroupID = "G"
        fixture.terminal.tabsDidReorder()
        fixture.terminal.updateTabColors()
        let (other, otherTabs) = try makeSortedWindow()
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        let group = (fixture.terminal.tabs() ?? []).filter { $0.tabGroupID == "G" }
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 dropTabViewItems: group.compactMap(\.tabViewItem),
                                 inTabBar: otherBar,
                                 beforeTabViewItem: otherTabs[0].tabViewItem,
                                 joiningGroupWithID: try firstSection(in: otherBar))

        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual(otherTabs + group, by: ===))
        XCTAssertEqual(tabs[1].tabGroupID, "G")
        XCTAssertEqual(tabs[3].tabGroupID, "G")
    }

    // A group dragged by its heading goes last, whole, and is never put
    // inside a section, which isn't a group.
    func testAGroupDroppedInASortedBarGoesLastAndKeepsItsGroup() throws {
        let tabs = try makeTabs(4)
        tabs[1].tabGroupID = "G"
        tabs[2].tabGroupID = "G"
        fixture.terminal.updateTabColors()
        let (other, otherTabs) = try makeSortedWindow()
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 dropGroupWithID: "G",
                                 members: [tabs[1], tabs[2]].compactMap(\.tabViewItem),
                                 inTabBar: otherBar,
                                 before: otherTabs[0].tabViewItem,
                                 parentGroupID: try firstSection(in: otherBar))

        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual(otherTabs + [tabs[1], tabs[2]], by: ===))
        XCTAssertEqual(tabs[1].tabGroupID, "G")
        XCTAssertEqual(tabs[2].tabGroupID, "G")
        XCTAssertNil(tabs[1].nestedTabGroupParentID)
        XCTAssertTrue((fixture.terminal.tabs() ?? []).elementsEqual([tabs[0], tabs[3]], by: ===))
    }

    func testSelectedTabsDroppedInTheirOwnSortedBarStayPut() throws {
        let tabs = try makeTabs(4)
        try pick(.status)
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 dropTabViewItems: [tabs[1], tabs[3]].compactMap(\.tabViewItem),
                                 inTabBar: try tabBar,
                                 beforeTabViewItem: tabs[0].tabViewItem,
                                 joiningGroupWithID: nil)
        XCTAssertEqual(try windowOrder(tabs), [0, 1, 2, 3])
    }

    // MARK: - Saving

    func testTheOrderIsSavedWithTheWindow() throws {
        try pick(.workingDirectory)
        let arrangement = try XCTUnwrap(fixture.terminal.arrangementExcludingTmuxTabs(false, includingContents: false))
        XCTAssertEqual(arrangement["Tab Bar Order"] as? Int, TabBarOrderMode.workingDirectory.rawValue)

        try pick(.manual)
        let restore = NSSelectorFromString("restoreTabBarOrderFromArrangement:")
        fixture.terminal.perform(restore, with: arrangement)
        XCTAssertEqual(try checkedOrder(), TabBarOrderMode.workingDirectory.rawValue)
    }

    // Moving the bar to the top puts the window's order and groups back by
    // itself. The selected tab may be in a collapsed group, which a sorted
    // bar doesn't expand, so its group expands then.
    func testMovingTheBarToTheTopRestoresGroupsAndExpandsTheSelectedTabs() throws {
        let tabs = try makeTabs(3)
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        for tab in tabs[1...] {
            tab.tabGroupID = "G"
            tab.tabGroupCollapsed = true
        }
        fixture.terminal.updateTabColors()
        setStatus("Waiting", on: tabs[2])
        try pick(.status)
        fixture.terminal.tabView().selectTabViewItem(tabs[2].tabViewItem)
        XCTAssertTrue(tabs[2].tabGroupCollapsed, "precondition: a sorted bar doesn't expand it")

        iTermPreferences.setInt(0 /* PSMTab_TopTab */, forKey: kPreferenceKeyTabPosition)
        // A resize lays out the bar, which asks for its insets.
        var frame = fixture.window.frame
        frame.size.width += 10
        fixture.window.setFrame(frame, display: false)
        waitUntil("the group expands") { !tabs[2].tabGroupCollapsed }
        XCTAssertEqual(try shown(tabs), ["0", "[]", "1", "2"], "the unnamed group's chip, then its tabs")
    }

    // Settings change the tab position and refresh the window, which updates
    // the groups before the bar is laid out.
    func testMovingTheBarToTheTopInSettingsExpandsTheSelectedTabsGroup() throws {
        let tabs = try makeTabs(3)
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        for tab in tabs[1...] {
            tab.tabGroupID = "G"
            tab.tabGroupCollapsed = true
        }
        fixture.terminal.updateTabColors()
        try pick(.status)
        fixture.terminal.tabView().selectTabViewItem(tabs[2].tabViewItem)
        XCTAssertTrue(tabs[2].tabGroupCollapsed, "precondition")

        iTermPreferences.setInt(0 /* PSMTab_TopTab */, forKey: kPreferenceKeyTabPosition)
        fixture.terminal.updateTabColors()
        XCTAssertFalse(tabs[2].tabGroupCollapsed)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[2])
    }

    // Restoring tmux tabs settles groups, which mustn't move the selection
    // out of a group the sorted bar doesn't show.
    func testSettlingGroupsLeavesTheSelectionWhileSorted() throws {
        let tabs = try makeTabs(3)
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        for tab in tabs[1...] {
            tab.tabGroupID = "G"
            tab.tabGroupCollapsed = true
        }
        fixture.terminal.updateTabColors()
        try pick(.status)
        fixture.terminal.tabView().selectTabViewItem(tabs[2].tabViewItem)
        fixture.terminal.perform(NSSelectorFromString("settleTabGroupsAfterDeferredExpansion"))
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[2], "the selection stays")
        XCTAssertTrue(tabs[1].tabGroupCollapsed, "groups are unchanged underneath")
    }

    // The bar can become able to show its order again by layout alone, as
    // when it moves back to the side or reappears in full screen.
    func testMovingTheBarBackToTheSideShowsTheOrderAgain() throws {
        let tabs = try makeTabs(3)
        setStatus("Waiting", on: tabs[2])
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "2", "[No Status]", "0", "1"])
        func resize() {
            var frame = fixture.window.frame
            frame.size.width += 10
            fixture.window.setFrame(frame, display: false)
        }
        iTermPreferences.setInt(0 /* PSMTab_TopTab */, forKey: kPreferenceKeyTabPosition)
        resize()
        waitUntil("the window's order") { (try? self.shown(tabs)) == ["0", "1", "2"] }
        iTermPreferences.setInt(2 /* PSMTab_LeftTab */, forKey: kPreferenceKeyTabPosition)
        resize()
        waitUntil("sorted again") { (try? self.shown(tabs)) == ["[Waiting]", "2", "[No Status]", "0", "1"] }
    }

    // An advanced setting hides the band the order control is in. With no
    // control to change the order back, the bar shows the window's order. The
    // choice is kept, and applies again when the band comes back.
    func testHidingTheBandShowsTheWindowsOrderUntilItComesBack() throws {
        let tabs = try makeTabs(3)
        setStatus("Waiting", on: tabs[2])
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "2", "[No Status]", "0", "1"])
        pinAdvancedSetting("HideTabBarSearchField", to: true)
        waitUntil("the window's order") { (try? self.shown(tabs)) == ["0", "1", "2"] }
        XCTAssertFalse(fixture.terminal.tabBarIsSorted())
        pinAdvancedSetting("HideTabBarSearchField", to: false)
        waitUntil("sorted again") { (try? self.shown(tabs)) == ["[Waiting]", "2", "[No Status]", "0", "1"] }
        XCTAssertEqual(try checkedOrder(), TabBarOrderMode.status.rawValue)
    }

    // A sorted bar shows no groups, so collapsing one wouldn't show, but
    // would move the selection out of it.
    func testCollapsingAGroupIsIgnoredWhileSorted() throws {
        let tabs = try makeTabs(3)
        for tab in tabs[1...] {
            tab.tabGroupID = "G"
        }
        fixture.terminal.updateTabColors()
        try pick(.status)
        fixture.terminal.tabView().selectTabViewItem(tabs[1].tabViewItem)
        let collapse = NSSelectorFromString("collapseTabGroup:animated:")
        typealias Collapse = @convention(c) (AnyObject, Selector, NSString, Bool) -> Void
        unsafeBitCast(fixture.terminal.method(for: collapse), to: Collapse.self)(fixture.terminal, collapse, "G", false)
        XCTAssertFalse(tabs[1].tabGroupCollapsed)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[1], "the selection stays")
    }

    // Moves stay among a group's tabs, which the window keeps together.
    func testMoveTabStaysInItsGroup() throws {
        let tabs = try makeTabs(3)
        for tab in tabs[0...1] {
            tab.tabGroupID = "G"
        }
        fixture.terminal.updateTabColors()
        try pick(.status)
        fixture.terminal.tabView().selectTabViewItem(tabs[1].tabViewItem)
        fixture.terminal.moveTabRight(nil)
        XCTAssertEqual(try windowOrder(tabs), [1, 0, 2], "wraps within the group")
        XCTAssertEqual(try shown(tabs), ["[No Status]", "1", "0", "2"])
    }

    // The headings name the priority patterns, so editing the list in
    // Settings renames and re-sorts them.
    func testEditingThePriorityListUpdatesTheHeadings() throws {
        let tabs = try makeTabs(2)
        setStatus("Waiting", on: tabs[1])
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "1", "[No Status]", "0"])
        StatusPrioritySettings.shared.restoreEntries([StatusPriorityEntry(pattern: "for input")])
        XCTAssertEqual(try shown(tabs), ["[Other]", "1", "[No Status]", "0"])
        StatusPrioritySettings.shared.restoreEntries([StatusPriorityEntry(pattern: "waiting")])
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "1", "[No Status]", "0"], "named by the custom pattern")
    }

    // A horizontal bar has no control, so it shows the window's order.
    func testAHorizontalBarShowsTheWindowsOrder() throws {
        let tabs = try makeTabs(3)
        setStatus("Waiting", on: tabs[2])
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "2", "[No Status]", "0", "1"])
        iTermPreferences.setInt(0 /* PSMTab_TopTab */, forKey: kPreferenceKeyTabPosition)
        fixture.terminal.updateTabColors()
        XCTAssertEqual(try shown(tabs), ["0", "1", "2"])
    }

    // Moving the active tab with others shows the tab next to it in the
    // order the bar shows, as closing it would, not its neighbor in the
    // window's order.
    func testMovingTheActiveTabWithOthersShowsItsNeighborInTheSortedBar() throws {
        let tabs = try makeTabs()
        setStatus("Working", on: tabs[1])
        setStatus("Done", on: tabs[2])
        setStatus("Waiting", on: tabs[3])
        try pick(.status)
        XCTAssertEqual(try shown(tabs), ["[Waiting]", "3", "[Done]", "2", "[Working]", "1", "[No Status]", "0"],
                       "precondition")
        fixture.terminal.tabView().selectTabViewItem(tabs[2].tabViewItem)
        XCTAssertFalse(iTermAdvancedSettingsModel.moveLeftAfterClosingTab(), "precondition")

        fixture.terminal.moveTabsToNewWindow([tabs[1], tabs[2]])

        let dest = try XCTUnwrap(tabs[2].realParentWindow() as? PseudoTerminal)
        defer {
            if let window = dest.window {
                TerminalWindowTestFixture.noteClosedWindow(window)
                window.close()
            }
        }
        XCTAssertFalse(dest === fixture.terminal, "The tabs did not move")
        XCTAssertTrue(try XCTUnwrap(fixture.terminal.tabs()).elementsEqual([tabs[0], tabs[3]], by: ===))
        // Below 2 in the bar, past 1, which moved too, is 0. Window order
        // would have picked 3.
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[0])
    }
}

// MARK: - Sorting

extension TabBarOrderWindowTests {
    private var sortMenu: NSMenu {
        get throws {
            return try XCTUnwrap(fixture.terminal.tabBarSearchController?.sortMenu)
        }
    }

    private func sortButton() throws -> NSButton {
        return try XCTUnwrap(fixture.terminal.tabBarSearchController?.sortButton)
    }

    private func pickSort(_ sort: TabBarSortMode) throws {
        let menu = try sortMenu
        let index = menu.indexOfItem(withTag: sort.rawValue)
        XCTAssertNotEqual(index, -1)
        menu.performActionForItem(at: index)
    }

    private func checkedSort() throws -> Int? {
        return try sortMenu.items.first { $0.state == .on }?.tag
    }

    // The tabs the bar shows, without headings.
    private func shownTabs(_ tabs: [PTYTab]) throws -> [String] {
        return try shown(tabs).filter { !$0.hasPrefix("[") }
    }

    private func retitle(_ tabs: [PTYTab], _ titles: [String]) {
        for (tab, title) in zip(tabs, titles) {
            tab.titleOverride = title
        }
        waitUntil("titles shown") {
            zip(tabs, titles).allSatisfy { $0.tabViewItem?.label.hasPrefix($1) == true }
        }
    }

    // Grouped by kind: none, by name, by time, by attention.
    func testTheSortMenuListsEverySortByKindAndStartsManual() throws {
        let menu = try sortMenu
        let layout = menu.items.map { $0.isSeparatorItem ? "-" : "\($0.tag)" }
        let sorts: [TabBarSortMode] = [.manual, .name, .recentlyUsed, .lastOutput, .created, .unread]
        let expected = sorts.map { "\($0.rawValue)" }
        XCTAssertEqual(layout, [expected[0], "-", expected[1], "-", expected[2], expected[3], expected[4],
                                "-", expected[5]])
        XCTAssertEqual(try checkedSort(), TabBarSortMode.manual.rawValue)
        XCTAssertGreaterThanOrEqual(try sortButton().frame.minX, try orderButton().frame.maxX, "after the group button")
    }

    // The buttons' tooltips say what each menu is for.
    func testTheMenusHaveNoHeadings() throws {
        XCTAssertTrue(try orderMenu.items.allSatisfy { $0.action != nil })
        XCTAssertTrue(try sortMenu.items.allSatisfy { $0.action != nil || $0.isSeparatorItem })
    }

    func testNoGroupingIsCalledNone() throws {
        let item = try XCTUnwrap(try orderMenu.item(withTag: TabBarOrderMode.manual.rawValue))
        XCTAssertEqual(item.title, "None")
    }

    func testTheSortButtonWorksInEveryGrouping() throws {
        _ = try makeTabs(2)
        XCTAssertTrue(try sortButton().isEnabled)
        try pick(.status)
        XCTAssertTrue(try sortButton().isEnabled)
    }

    // With no grouping the bar shows the window's tab groups. The sort works
    // within each group and among the ungrouped tabs around them, and the
    // groups keep their places.
    func testWithNoGroupingTheSortKeepsTheWindowsGroups() throws {
        let tabs = try makeTabs(4)
        retitle(tabs, ["d", "c", "b", "a"])
        for tab in tabs[1...2] {
            tab.tabGroupID = "G"
        }
        fixture.terminal.updateTabColors()
        try pickSort(.name)
        let shown = try shown(tabs)
        XCTAssertEqual(shown.filter { $0.hasPrefix("[") }.count, 1, "the group chip: \(shown)")
        XCTAssertEqual(shown.filter { !$0.hasPrefix("[") }, ["0", "2", "1", "3"], "sorted within the group")
        XCTAssertEqual(try windowOrder(tabs), [0, 1, 2, 3])
    }

    func testWithNoGroupingAndASortGroupsStillCollapse() throws {
        let tabs = try makeTabs(3)
        retitle(tabs, ["c", "b", "a"])
        for tab in tabs[1...] {
            tab.tabGroupID = "G"
        }
        fixture.terminal.updateTabColors()
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        try pickSort(.name)
        let collapse = NSSelectorFromString("collapseTabGroup:animated:")
        typealias Collapse = @convention(c) (AnyObject, Selector, NSString, Bool) -> Void
        unsafeBitCast(fixture.terminal.method(for: collapse), to: Collapse.self)(fixture.terminal, collapse, "G", false)
        XCTAssertTrue(tabs[1].tabGroupCollapsed)
        XCTAssertEqual(try shownTabs(tabs), ["0"], "the group's tabs are hidden")
    }

    // Groups are shown, so pinning a group's tab visibly pins the group.
    func testWithNoGroupingAndASortPinningWorks() throws {
        let tabs = try makeTabs(3)
        try pickSort(.name)
        fixture.terminal.tabView().selectTabViewItem(tabs[2].tabViewItem)
        fixture.terminal.togglePinTab(nil)
        XCTAssertTrue(tabs[2].isPinned)
    }

    // As with sections, a tab can leave for another window but not be
    // reordered: the bar's order isn't the window's, so a drop position would
    // mean nothing.
    func testWithNoGroupingAndASortATabCanBeDraggedOutButNotWithinIt() throws {
        let tabs = try makeTabs(2)
        let bar = try tabBar
        let delegate = try XCTUnwrap(bar.delegate)
        try pickSort(.name)
        XCTAssertEqual(delegate.tabView?(fixture.terminal.tabView(), shouldDrag: tabs[0].tabViewItem, fromTabBar: bar), true)
        XCTAssertEqual(delegate.tabView?(fixture.terminal.tabView(), shouldDrop: tabs[0].tabViewItem, inTabBar: bar, moveSourceWindow: nil), false)
    }

    // The bar shows groups, so a group can be dragged out by its heading.
    func testWithNoGroupingAndASortAGroupCanBeDraggedOut() throws {
        let tabs = try makeTabs(3)
        tabs[1].tabGroupID = "G"
        tabs[2].tabGroupID = "G"
        fixture.terminal.updateTabColors()
        try pickSort(.name)
        XCTAssertTrue(fixture.terminal.tabView(fixture.terminal.tabView(), shouldDragTabGroup: "G"))
    }

    func testWithNoGroupingAndASortAGroupDroppedInItsOwnBarStaysPut() throws {
        let tabs = try makeTabs(4)
        tabs[1].tabGroupID = "G"
        tabs[2].tabGroupID = "G"
        fixture.terminal.updateTabColors()
        try pickSort(.name)
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 dropGroupWithID: "G",
                                 members: [tabs[1], tabs[2]].compactMap(\.tabViewItem),
                                 inTabBar: try tabBar,
                                 before: nil,
                                 parentGroupID: nil)
        XCTAssertEqual(try windowOrder(tabs), [0, 1, 2, 3])
    }

    // A group the bar shows is a group to join, wherever the bar shows it.
    func testATabDroppedInsideAGroupOfASortedBarWithNoGroupingJoinsIt() throws {
        let tabs = try makeTabs(2)
        let (other, otherTabs) = try makeSortedWindow(tabs: 3, groups: ["H", "H", nil])
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        let item = try XCTUnwrap(tabs[1].tabViewItem)
        fixture.terminal.tabView().removeTabViewItem(item)
        // First in the window, so it can only end up after the group's
        // other tabs by going last in the group it joined.
        other.terminal.insert(tabs[1], at: 0)
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 didDrop: item,
                                 inTabBar: otherBar,
                                 joiningGroupWithID: "H")

        XCTAssertEqual(tabs[1].tabGroupID, "H")
        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual([otherTabs[0], otherTabs[1], tabs[1], otherTabs[2]], by: ===),
                      "with its group's other tabs")
    }

    // A script that moves a tab into a sorted window names the place it
    // goes in the window's order, unlike a drop among tabs the bar shows
    // out of that order.
    func testATabAScriptMovesIntoASortedWindowStaysWhereItWasPut() throws {
        let tabs = try makeTabs(2)
        let (other, otherTabs) = try makeSortedWindow(tabs: 3, groups: ["H", "H", nil])
        fixture.terminal.tabView().removeTabViewItem(try XCTUnwrap(tabs[1].tabViewItem))
        other.terminal.insert(tabs[1], at: 0)
        fixture.terminal.didDonateTab(tabs[1], toWindowController: other.terminal, joiningGroupWithID: nil)

        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual([tabs[1]] + otherTabs, by: ===))
        XCTAssertNil(tabs[1].tabGroupID)
    }

    // The bar shows sections, but the script names a place in the window's
    // order, where the window's groups still are.
    func testATabAScriptMovesBetweenAGroupsTabsInASectionedWindowJoinsIt() throws {
        let tabs = try makeTabs(2)
        let (other, otherTabs) = try makeSortedWindow(tabs: 3)
        for (tab, group) in zip(otherTabs, ["H", "H", nil]) {
            tab.tabGroupID = group
        }
        other.terminal.updateTabColors()
        XCTAssertTrue(other.terminal.tabBarHidesTabGroups(), "precondition")
        fixture.terminal.tabView().removeTabViewItem(try XCTUnwrap(tabs[1].tabViewItem))
        other.terminal.insert(tabs[1], at: 1)
        fixture.terminal.didDonateTab(tabs[1], toWindowController: other.terminal, joiningGroupWithID: nil)

        XCTAssertEqual(tabs[1].tabGroupID, "H")
        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual([otherTabs[0], tabs[1], otherTabs[1], otherTabs[2]], by: ===))
    }

    func testATabAScriptMovesBetweenAGroupsTabsInASortedWindowJoinsIt() throws {
        let tabs = try makeTabs(2)
        let (other, otherTabs) = try makeSortedWindow(tabs: 3, groups: ["H", "H", nil])
        fixture.terminal.tabView().removeTabViewItem(try XCTUnwrap(tabs[1].tabViewItem))
        other.terminal.insert(tabs[1], at: 1)
        fixture.terminal.didDonateTab(tabs[1], toWindowController: other.terminal, joiningGroupWithID: nil)

        XCTAssertEqual(tabs[1].tabGroupID, "H")
        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual([otherTabs[0], tabs[1], otherTabs[1], otherTabs[2]], by: ===))
    }

    func testATabDroppedOutsideTheGroupsOfASortedBarWithNoGroupingJoinsNone() throws {
        let tabs = try makeTabs(2)
        tabs[1].tabGroupID = "G"
        fixture.terminal.updateTabColors()
        let (other, otherTabs) = try makeSortedWindow(tabs: 3, groups: ["H", "H", nil])
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        let item = try XCTUnwrap(tabs[1].tabViewItem)
        fixture.terminal.tabView().removeTabViewItem(item)
        other.terminal.insert(tabs[1], at: 1)
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 didDrop: item,
                                 inTabBar: otherBar,
                                 joiningGroupWithID: nil)

        XCTAssertNil(tabs[1].tabGroupID)
        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual(otherTabs + [tabs[1]], by: ===), "last")
    }

    func testSelectedTabsDroppedInsideAGroupOfASortedBarWithNoGroupingJoinIt() throws {
        let tabs = try makeTabs(4)
        let (other, otherTabs) = try makeSortedWindow(tabs: 3, groups: ["H", "H", nil])
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 dropTabViewItems: [tabs[1], tabs[3]].compactMap(\.tabViewItem),
                                 inTabBar: otherBar,
                                 beforeTabViewItem: otherTabs[2].tabViewItem,
                                 joiningGroupWithID: "H")

        XCTAssertEqual(tabs[1].tabGroupID, "H")
        XCTAssertEqual(tabs[3].tabGroupID, "H")
        XCTAssertTrue((other.terminal.tabs() ?? []).elementsEqual([otherTabs[0], otherTabs[1], tabs[1], tabs[3], otherTabs[2]], by: ===),
                      "with their group's other tabs")
    }

    func testAGroupDroppedInsideAGroupOfASortedBarWithNoGroupingNestsInIt() throws {
        let tabs = try makeTabs(4)
        tabs[1].tabGroupID = "G"
        tabs[2].tabGroupID = "G"
        fixture.terminal.updateTabColors()
        let (other, otherTabs) = try makeSortedWindow(tabs: 3, groups: ["H", "H", nil])
        let otherBar = try XCTUnwrap(other.terminal.tabBarControl())
        fixture.terminal.tabView(fixture.terminal.tabView(),
                                 dropGroupWithID: "G",
                                 members: [tabs[1], tabs[2]].compactMap(\.tabViewItem),
                                 inTabBar: otherBar,
                                 before: otherTabs[2].tabViewItem,
                                 parentGroupID: "H")

        XCTAssertEqual(tabs[1].tabGroupID, "G")
        XCTAssertEqual(tabs[2].tabGroupID, "G")
        XCTAssertEqual(tabs[1].nestedTabGroupParentID, "H")
        XCTAssertEqual(tabs[2].nestedTabGroupParentID, "H")
        XCTAssertTrue((fixture.terminal.tabs() ?? []).elementsEqual([tabs[0], tabs[3]], by: ===))
    }

    // Next Tab Group steps over a whole group, in the order the bar shows.
    func testWithNoGroupingAndASortNextTabGroupGoesInTheOrderTheBarShows() throws {
        let tabs = try makeTabs(4)
        retitle(tabs, ["b", "a", "z", "y"])
        for tab in tabs[2...] {
            tab.tabGroupID = "G"
        }
        fixture.terminal.updateTabColors()
        try pickSort(.name)
        XCTAssertEqual(try shownTabs(tabs), ["1", "0", "3", "2"])
        fixture.terminal.tabView().selectTabViewItem(tabs[1].tabViewItem)
        let next = NSSelectorFromString("nextTabGroup:")
        fixture.terminal.perform(next, with: nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[0], "an ungrouped tab steps like Next Tab")
        fixture.terminal.perform(next, with: nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[3], "the group's first tab as shown")
        fixture.terminal.perform(next, with: nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[1], "over the group, wrapping around")
    }

    // As without a sort, Next Tab goes into a collapsed group and opens it.
    func testWithNoGroupingAndASortNextTabEntersACollapsedGroup() throws {
        let tabs = try makeTabs(4)
        retitle(tabs, ["a", "c", "b", "d"])
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        for tab in tabs[1...2] {
            tab.tabGroupID = "G"
            tab.tabGroupCollapsed = true
        }
        fixture.terminal.updateTabColors()
        try pickSort(.name)
        XCTAssertEqual(try shownTabs(tabs), ["0", "3"], "precondition: G is collapsed")
        fixture.terminal.nextTab(nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[2], "the group's first tab as shown")
        XCTAssertFalse(tabs[2].tabGroupCollapsed, "and the group opens")
    }

    private var orderController: TabBarOrderController {
        get throws {
            let selector = NSSelectorFromString("tabBarOrderController")
            return try XCTUnwrap(fixture.terminal.perform(selector)?.takeUnretainedValue() as? TabBarOrderController)
        }
    }

    // Selecting a tab makes it the most recently used, which would move it to
    // the top while the user steps through tabs, so Next Tab would go back
    // and forth between two. The bar keeps its order until selections stop.
    func testSteppingThroughARecentlyUsedBarKeepsItsOrderUntilSelectionsStop() throws {
        let saved = TabBarOrderController.selectionHoldDuration
        TabBarOrderController.selectionHoldDuration = 3600
        defer { TabBarOrderController.selectionHoldDuration = saved }
        let tabs = try makeTabs(4)
        for (tab, ordinal) in zip(tabs, [40, 30, 20, 10]) {
            tab.activeSession.lastActivityOrdinal = ordinal
        }
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        try pickSort(.recentlyUsed)
        XCTAssertEqual(try shownTabs(tabs), ["0", "1", "2", "3"])
        fixture.terminal.nextTab(nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[1])
        // As selecting it does.
        tabs[1].activeSession.lastActivityOrdinal = 1_000_000
        fixture.terminal.updateTabColors()
        XCTAssertEqual(try shownTabs(tabs), ["0", "1", "2", "3"], "held while stepping")
        fixture.terminal.nextTab(nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[2], "on to the next tab shown")
        try orderController.releaseSelectionHold()
        // Selecting also stamps tabs as used, at a time and with values the
        // test doesn't control, so compare with what they hold by then.
        waitUntil("re-sorted once selections stop") {
            let byRecency = tabs.indices.sorted {
                tabs[$0].activeSession.lastActivityOrdinal > tabs[$1].activeSession.lastActivityOrdinal
            }
            return (try? self.shownTabs(tabs)) == byRecency.map(String.init)
        }
        XCTAssertNotEqual(try shownTabs(tabs).first, "0", "a tab selected since is first")
    }

    // Most inputs change without telling anyone and the bar shows them when
    // a poll notices. Until then Next Tab goes by what the bar shows, not by
    // the order tabs would sort in now.
    func testNextTabGoesByTheOrderShownBeforeAPollNoticesAChange() throws {
        let tabs = try makeTabs(3)
        setDirectory("/tmp/one", on: tabs[0])
        setDirectory("/tmp/two", on: tabs[1])
        setDirectory("/tmp/one", on: tabs[2])
        try pick(.workingDirectory)
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        try orderController.releaseSelectionHold()
        XCTAssertEqual(try shownTabs(tabs), ["0", "2", "1"])
        setDirectory("/tmp/two", on: tabs[2])
        XCTAssertEqual(try shownTabs(tabs), ["0", "2", "1"], "precondition: no poll has noticed yet")
        fixture.terminal.nextTab(nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[2], "the tab shown after it")
    }

    func testWithNoGroupingNextTabGoesInTheOrderTheBarShows() throws {
        let tabs = try makeTabs(3)
        retitle(tabs, ["c", "b", "a"])
        try pickSort(.name)
        fixture.terminal.tabView().selectTabViewItem(tabs[2].tabViewItem)
        fixture.terminal.nextTab(nil)
        XCTAssertTrue(fixture.terminal.currentTab() === tabs[1])
    }

    func testSortingByNameReordersTheBarButNotTheWindow() throws {
        let tabs = try makeTabs(4)
        retitle(tabs, ["d", "b", "c", "a"])
        try pick(.status)
        try pickSort(.name)
        XCTAssertEqual(try shownTabs(tabs), ["3", "1", "2", "0"])
        XCTAssertEqual(try windowOrder(tabs), [0, 1, 2, 3])
        XCTAssertEqual(try drawnTopToBottom(tabs), ["3", "1", "2", "0"], "drawn in that order too")
    }

    func testPickingTheSortAgainReversesItAndTheMenuShowsWhichWay() throws {
        let tabs = try makeTabs(3)
        retitle(tabs, ["b", "a", "c"])
        try pick(.status)
        try pickSort(.name)
        let item = try XCTUnwrap(try sortMenu.item(withTag: TabBarSortMode.name.rawValue))
        let down = item.image
        XCTAssertNotNil(down)
        try pickSort(.name)
        XCTAssertEqual(try shownTabs(tabs), ["2", "0", "1"])
        XCTAssertEqual(try checkedSort(), TabBarSortMode.name.rawValue, "still Name")
        XCTAssertNotNil(item.image)
        XCTAssertFalse(item.image === down, "the arrow turns over")
        try pickSort(.name)
        XCTAssertEqual(try shownTabs(tabs), ["1", "0", "2"], "and back")
    }

    func testPickingAnotherSortStartsInItsUsualDirection() throws {
        let tabs = try makeTabs(3)
        retitle(tabs, ["b", "a", "c"])
        try pick(.status)
        try pickSort(.name)
        try pickSort(.name)
        try pickSort(.created)
        XCTAssertEqual(try shownTabs(tabs), ["0", "1", "2"], "oldest first")
    }

    func testTheSortButtonIsTintedWhileSorting() throws {
        _ = try makeTabs(2)
        try pick(.status)
        XCTAssertEqual(try sortButton().contentTintColor, .secondaryLabelColor)
        try pickSort(.name)
        XCTAssertEqual(try sortButton().contentTintColor, .controlAccentColor)
        try pickSort(.manual)
        XCTAssertEqual(try sortButton().contentTintColor, .secondaryLabelColor)
    }

    func testCreationTimeSortsByWhenTabsWereMade() throws {
        let tabs = try makeTabs(3)
        retitle(tabs, ["c", "a", "b"])
        try pick(.status)
        try pickSort(.created)
        XCTAssertEqual(try shownTabs(tabs), ["0", "1", "2"])
        try pickSort(.created)
        XCTAssertEqual(try shownTabs(tabs), ["2", "1", "0"], "newest first when reversed")
    }

    func testRecentlyUsedPutsTheLastUsedTabFirst() throws {
        let tabs = try makeTabs(3)
        tabs[0].activeSession.lastActivityOrdinal = 5
        tabs[1].activeSession.lastActivityOrdinal = 9
        tabs[2].activeSession.lastActivityOrdinal = 1
        try pick(.status)
        try pickSort(.recentlyUsed)
        XCTAssertEqual(try shownTabs(tabs), ["1", "0", "2"])
    }

    // Each grouping hands its tabs to the sort.
    func testTheSortAppliesInEveryGrouping() throws {
        let tabs = try makeTabs(4)
        retitle(tabs, ["d", "b", "c", "a"])
        for mode: TabBarOrderMode in [.manual, .status, .workingDirectory] {
            try pick(mode)
            try pickSort(.name)
            let shown = try shown(tabs)
            // Every tab is in one section here, so the whole list is sorted.
            XCTAssertEqual(shown.filter { !$0.hasPrefix("[") }, ["3", "1", "2", "0"], "grouping \(mode.rawValue): \(shown)")
            try pickSort(.manual)
        }
    }

    func testRenamingATabResortsTheBar() throws {
        let tabs = try makeTabs(3)
        try pick(.status)
        try pickSort(.name)
        XCTAssertEqual(try shownTabs(tabs), ["0", "1", "2"])
        tabs[0].titleOverride = "z"
        waitUntil("resorted after a rename") {
            (try? self.shownTabs(tabs)) == ["1", "2", "0"]
        }
    }

    func testANewTabLandsInItsSortedPlace() throws {
        let tabs = try makeTabs(3)
        retitle(tabs, ["b", "d", "f"])
        try pick(.status)
        try pickSort(.name)
        _ = fixture.addTab()
        let all = try XCTUnwrap(fixture.terminal.tabs())
        let added = try XCTUnwrap(all.last)
        added.titleOverride = "c"
        waitUntil("the new tab is sorted in") {
            (try? self.shownTabs(all)) == ["0", "3", "1", "2"]
        }
    }

    func testClosingATabWhileSortedKeepsTheRestSorted() throws {
        let tabs = try makeTabs(4)
        retitle(tabs, ["d", "b", "c", "a"])
        try pick(.status)
        try pickSort(.name)
        fixture.terminal.close(tabs[1])
        let left = try XCTUnwrap(fixture.terminal.tabs())
        XCTAssertEqual(left.count, 3)
        waitUntil("still sorted") {
            (try? self.shownTabs(left)) == ["2", "1", "0"]
        }
    }

    // MARK: Saving the sort

    func testTheSortIsSavedWithTheWindow() throws {
        try pick(.workingDirectory)
        try pickSort(.name)
        try pickSort(.name)
        let arrangement = try XCTUnwrap(fixture.terminal.arrangementExcludingTmuxTabs(false, includingContents: false))
        XCTAssertEqual(arrangement["Tab Bar Order"] as? Int, TabBarOrderMode.workingDirectory.rawValue)
        XCTAssertEqual(arrangement["Tab Bar Sort"] as? Int, TabBarSortMode.name.rawValue)
        XCTAssertEqual(arrangement["Tab Bar Sort Reversed"] as? Bool, true)

        try pick(.manual)
        try pickSort(.manual)
        let restore = NSSelectorFromString("restoreTabBarOrderFromArrangement:")
        fixture.terminal.perform(restore, with: arrangement)
        XCTAssertEqual(try checkedOrder(), TabBarOrderMode.workingDirectory.rawValue)
        XCTAssertEqual(try checkedSort(), TabBarSortMode.name.rawValue)
        XCTAssertEqual(fixture.terminal.tabBarSearchController?.reversed, true)
    }

    func testEveryGroupingAndSortRoundTrips() throws {
        let restore = NSSelectorFromString("restoreTabBarOrderFromArrangement:")
        for mode: TabBarOrderMode in [.manual, .status, .workingDirectory] {
            for sort: TabBarSortMode in [.name, .created, .lastOutput, .recentlyUsed, .unread] {
                for reversed in [false, true] {
                    try pick(mode)
                    try pickSort(.manual)
                    try pickSort(sort)
                    if reversed {
                        try pickSort(sort)
                    }
                    let arrangement = try XCTUnwrap(fixture.terminal.arrangementExcludingTmuxTabs(false, includingContents: false))
                    try pick(.manual)
                    try pickSort(.manual)
                    fixture.terminal.perform(restore, with: arrangement)
                    let label = "\(mode.rawValue)/\(sort.rawValue)/\(reversed)"
                    XCTAssertEqual(try checkedOrder(), mode.rawValue, label)
                    XCTAssertEqual(try checkedSort(), sort.rawValue, label)
                    XCTAssertEqual(fixture.terminal.tabBarSearchController?.reversed, reversed, label)
                }
            }
        }
    }

    func testAnArrangementFromBeforeSortingRestoresManualSort() throws {
        let restore = NSSelectorFromString("restoreTabBarOrderFromArrangement:")
        fixture.terminal.perform(restore, with: ["Tab Bar Order": TabBarOrderMode.status.rawValue] as NSDictionary)
        XCTAssertEqual(try checkedOrder(), TabBarOrderMode.status.rawValue)
        XCTAssertEqual(try checkedSort(), TabBarSortMode.manual.rawValue)
    }

    func testUnknownSavedValuesAreIgnored() throws {
        try pick(.status)
        try pickSort(.name)
        let restore = NSSelectorFromString("restoreTabBarOrderFromArrangement:")
        fixture.terminal.perform(restore, with: ["Tab Bar Order": 99, "Tab Bar Sort": -1,
                                                 "Tab Bar Sort Reversed": "yes"] as NSDictionary)
        XCTAssertEqual(try checkedOrder(), TabBarOrderMode.status.rawValue)
        XCTAssertEqual(try checkedSort(), TabBarSortMode.name.rawValue)
    }

    // 6 was Scrollback Size, which was removed before it shipped. A window
    // saved with it comes back unsorted.
    func testTheRemovedScrollbackSortRestoresAsManual() throws {
        let restore = NSSelectorFromString("restoreTabBarOrderFromArrangement:")
        fixture.terminal.perform(restore, with: ["Tab Bar Sort": 6] as NSDictionary)
        XCTAssertEqual(try checkedSort(), TabBarSortMode.manual.rawValue)
    }

    // When the sort gives every tab its own place, Move Tab can't move one,
    // so its menu items are off rather than doing nothing.
    // Whether the window enables the menu item with this action.
    private func validate(_ action: String) -> Bool {
        typealias Validate = @convention(c) (AnyObject, Selector, NSMenuItem) -> Bool
        let item = NSMenuItem(title: "", action: NSSelectorFromString(action), keyEquivalent: "")
        let selector = NSSelectorFromString("validateMenuItem:")
        return unsafeBitCast(fixture.terminal.method(for: selector), to: Validate.self)(fixture.terminal, selector, item)
    }

    func testMoveTabIsOffWhenTheSortLeavesNoRoom() throws {
        let tabs = try makeTabs(3)
        retitle(tabs, ["c", "a", "b"])
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        XCTAssertTrue(validate("moveTabLeft:"), "precondition")
        try pick(.status)
        XCTAssertTrue(validate("moveTabRight:"), "unsorted, tabs with the same status trade places")
        try pickSort(.name)
        XCTAssertFalse(validate("moveTabLeft:"))
        XCTAssertFalse(validate("moveTabRight:"))
        retitle(tabs, ["a", "a", "b"])
        // Nothing says when a title changes. Show it now, as a poll would.
        fixture.terminal.updateTabColors()
        XCTAssertTrue(validate("moveTabRight:"), "tabs with the same name trade places")
    }

    // Move Tab ends a search that hides the current tab, then moves it, so
    // the menu item is on when the move could happen once the search ends.
    func testMoveTabIsOnWhenASearchHidesTheCurrentTabOfASortedBar() throws {
        let tabs = try makeTabs(3)
        retitle(tabs, ["a", "a", "b"])
        fixture.terminal.tabView().selectTabViewItem(tabs[0].tabViewItem)
        try pick(.status)
        try pickSort(.name)
        let field = try searchField()
        field.stringValue = "b"
        field.sendAction(field.action, to: field.target)
        XCTAssertEqual(try shownTabs(tabs), ["2"], "precondition: the current tab is hidden")
        XCTAssertTrue(validate("moveTabRight:"))
    }
}

// MARK: - Creation time across restoration

extension TabBarOrderWindowTests {
    private func restore(_ arrangement: [AnyHashable: Any]) throws -> PTYTab {
        let restored = try XCTUnwrap(PTYTab(arrangement: arrangement,
                                            named: nil,
                                            inTerminal: fixture.terminal,
                                            hasFlexibleView: false,
                                            viewMap: nil,
                                            sessionMap: nil,
                                            tmuxController: nil,
                                            partialAttachments: nil,
                                            reservedTabGUIDs: Set(),
                                            options: nil))
        fixture.terminal.insert(restored, at: Int32(fixture.terminal.numberOfTabs()))
        return restored
    }

    // Restoring a window (which saves contents) keeps when each session was
    // first created, so Creation Time sorts as before the restart.
    func testARestoredSessionKeepsItsOriginalCreationTime() throws {
        let tab = try XCTUnwrap(try makeTabs(1).first)
        let session = try XCTUnwrap(tab.sessions()?.first)
        let original = try XCTUnwrap(session.originalCreationDate)
        let arrangement = try XCTUnwrap(tab.arrangement(withContents: true))
        let later = Date().addingTimeInterval(0.01)
        waitUntil("time passes") { Date() > later }

        let restored = try XCTUnwrap(try restore(arrangement).sessions()?.first)
        XCTAssertFalse(restored === session, "precondition: a new session")
        XCTAssertEqual(try XCTUnwrap(restored.originalCreationDate).timeIntervalSinceReferenceDate,
                       original.timeIntervalSinceReferenceDate, accuracy: 0.001)
    }

    // A duplicate is a new tab, so it counts from when it was made.
    func testADuplicatedTabCountsFromItsDuplication() throws {
        let tab = try XCTUnwrap(try makeTabs(1).first)
        let original = try XCTUnwrap(tab.sessions()?.first?.originalCreationDate)
        let arrangement = try XCTUnwrap(tab.arrangementForDuplication())
        let later = Date().addingTimeInterval(0.01)
        waitUntil("time passes") { Date() > later }

        let duplicate = try XCTUnwrap(try restore(arrangement).sessions()?.first)
        XCTAssertGreaterThan(try XCTUnwrap(duplicate.originalCreationDate), original)
    }

    // Sorting by Creation Time goes by the original times after a restore.
    func testCreationTimeSortSurvivesARestore() throws {
        let tabs = try makeTabs(2)
        let arrangements = try tabs.map { try XCTUnwrap($0.arrangement(withContents: true)) }
        let later = Date().addingTimeInterval(0.01)
        waitUntil("time passes") { Date() > later }
        // Restore the newer tab first, so restore order and creation order differ.
        let restored = [try restore(arrangements[1]), try restore(arrangements[0])]
        for tab in tabs {
            fixture.terminal.close(tab)
        }
        retitle(restored, ["newer", "older"])
        try pick(.status)
        try pickSort(.created)
        XCTAssertEqual(try shownTabs(restored).filter { !$0.hasPrefix("[") }, ["1", "0"])
    }
}
