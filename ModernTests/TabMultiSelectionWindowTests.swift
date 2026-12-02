//
//  TabMultiSelectionWindowTests.swift
//  ModernTests
//
//  The tab selection in a real terminal window: switching tabs with the
//  keyboard ends it, closing a selected tab keeps the rest, dragging a tab
//  ends it, and the “Select tabs on mouse-down?” setting reaches new windows
//  without changing what Cmd- and Shift-click do. These drive the real tab
//  bar of a terminal window with NSEvents.
//

import XCTest
@testable import iTerm2SharedARC

final class TabMultiSelectionWindowTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?
    private var dragDriver: FakeTabDragSessionDriver?
    private var savedDragDriver: PSMTabDragSessionDriver?

    override func setUp() {
        super.setUp()
        fixture = makeFixture()
    }

    override func tearDown() {
        if dragDriver != nil {
            PSMTabDragAssistant.shared().finishDrag()
            PSMTabDragAssistant.shared().dragSessionDriver = savedDragDriver
            savedDragDriver = nil
            dragDriver = nil
        }
        fixture?.close()
        fixture = nil
        super.tearDown()
    }

    // Four tabs: more don't fit in the fixture's window.
    private func makeFixture() -> TerminalWindowTestFixture {
        let fixture = TerminalWindowTestFixture()
        for _ in 0..<3 {
            fixture.addTab()
        }
        return fixture
    }

    private func terminal() throws -> PseudoTerminal {
        return try XCTUnwrap(fixture?.terminal)
    }

    private func tabs() throws -> [PTYTab] {
        return try terminal().tabs() ?? []
    }

    private func tabBar() throws -> PSMTabBarControl {
        let bar = try XCTUnwrap(terminal().tabBarControl())
        // Cmd-click toggles only in the key window, and the test host isn't
        // the active app.
        bar.windowIsKeyForTesting = NSNumber(value: true)
        return bar
    }

    private func location(of tab: PTYTab) throws -> NSPoint {
        let bar = try tabBar()
        bar.updateWithoutAnimation()
        let cells = bar.cells().compactMap { $0 as? PSMTabBarCell }
        let cell = try XCTUnwrap(cells.first {
            ($0.representedObject as? NSTabViewItem) === tab.tabViewItem && !$0.isTabGroupChip
        })
        XCTAssertFalse(cell.frame.isEmpty, "The tab to click has no frame")
        return bar.convert(NSPoint(x: cell.frame.midX, y: cell.frame.midY), to: nil)
    }

    private func event(_ type: NSEvent.EventType,
                       at location: NSPoint,
                       modifiers: NSEvent.ModifierFlags,
                       clickCount: Int) throws -> NSEvent {
        let window = try XCTUnwrap(fixture?.window)
        return try XCTUnwrap(NSEvent.mouseEvent(with: type,
                                                location: location,
                                                modifierFlags: modifiers,
                                                timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber,
                                                context: nil,
                                                eventNumber: 0,
                                                clickCount: clickCount,
                                                pressure: 1))
    }

    // A complete click (down and up) in the middle of `tab`'s cell.
    private func click(_ tab: PTYTab, modifiers: NSEvent.ModifierFlags = [], clickCount: Int = 1) throws {
        let bar = try tabBar()
        let point = try location(of: tab)
        bar.mouseDown(with: try event(.leftMouseDown, at: point, modifiers: modifiers, clickCount: clickCount))
        bar.mouseUp(with: try event(.leftMouseUp, at: point, modifiers: modifiers, clickCount: clickCount))
    }

    // Click `active`, then Cmd-click each of `others`.
    private func cmdSelect(_ others: [Int], active: Int) throws {
        let all = try tabs()
        try click(all[active])
        for index in others {
            try click(all[index], modifiers: .command)
        }
    }

    private func selectedIndexes() throws -> [Int] {
        let all = try tabs()
        return try tabBar().multiSelectedTabViewItems.compactMap { item in
            all.firstIndex { $0.tabViewItem === item }
        }
    }

    private func currentIndex() throws -> Int? {
        let all = try tabs()
        let current = try terminal().currentTab()
        return all.firstIndex { $0 === current }
    }

    // MARK: - Ending the selection

    func testSwitchingTabsWithTheKeyboardEndsTheSelection() throws {
        // Cmd-Shift-] and Ctrl-Tab run nextTab:, Cmd-Shift-[ and Ctrl-Shift-Tab
        // previousTab:.
        for action in ["nextTab:", "previousTab:"] {
            try cmdSelect([2, 3], active: 1)
            XCTAssertEqual(try selectedIndexes(), [1, 2, 3], "precondition for \(action)")
            _ = try terminal().perform(NSSelectorFromString(action), with: nil)
            XCTAssertEqual(try selectedIndexes(), [], action)
            XCTAssertNotEqual(try currentIndex(), 1, "\(action) switched tabs")
        }
    }

    func testClosingASelectedTabOtherThanTheActiveOneKeepsTheRestSelected() throws {
        let all = try tabs()
        try cmdSelect([1, 3], active: 0)
        try terminal().close(all[1])
        XCTAssertTrue(try tabBar().multiSelectedTabViewItems.elementsEqual([all[0], all[3]].compactMap(\.tabViewItem), by: ===))
        XCTAssertTrue(try terminal().currentTab() === all[0])
    }

    func testDraggingATabEndsTheSelection() throws {
        // Never arm a real NSDraggingSession; see FakeTabDragSessionDriver.
        let driver = FakeTabDragSessionDriver()
        savedDragDriver = PSMTabDragAssistant.shared().dragSessionDriver
        PSMTabDragAssistant.shared().dragSessionDriver = driver
        dragDriver = driver
        let bar = try tabBar()
        // On mouse-up the button going down doesn't end the selection, so only
        // the drag can.
        bar.selectsTabsOnMouseDown = false
        let all = try tabs()
        try cmdSelect([2, 3], active: 1)
        XCTAssertEqual(try selectedIndexes(), [1, 2, 3], "precondition")
        let start = try location(of: all[2])
        bar.mouseDown(with: try event(.leftMouseDown, at: start, modifiers: [], clickCount: 1))
        XCTAssertEqual(try selectedIndexes(), [1, 2, 3], "the button going down already ended it")
        // The first drag event only records where the drag started.
        bar.mouseDragged(with: try event(.leftMouseDragged, at: start, modifiers: [], clickCount: 1))
        let end = NSPoint(x: start.x + 4 * CGFloat(bar.minimumTabDragDistance), y: start.y)
        bar.mouseDragged(with: try event(.leftMouseDragged, at: end, modifiers: [], clickCount: 1))
        XCTAssertEqual(driver.startedSessionCount, 1, "precondition: the drag began")
        XCTAssertEqual(try selectedIndexes(), [])
    }

    // MARK: - Select tabs on mouse-down

    func testSelectingOnMouseDownOrUpGivesTheSameSelection() throws {
        for selectsOnMouseDown in [true, false] {
            try withAdvancedSetting("SelectsTabsOnMouseDown", selectsOnMouseDown) {
                // The setting is read when a window is made.
                fixture?.close()
                fixture = makeFixture()
                XCTAssertEqual(try tabBar().selectsTabsOnMouseDown, selectsOnMouseDown)
                let label = "selectsTabsOnMouseDown=\(selectsOnMouseDown)"

                // Each Cmd-click toggles once, and none switches tabs.
                try cmdSelect([1, 3], active: 0)
                XCTAssertEqual(try selectedIndexes(), [0, 1, 3], label)
                XCTAssertEqual(try currentIndex(), 0, label)

                // A Shift-click ranges from the tab on show, and Cmd-click adds
                // to the range.
                let all = try tabs()
                try click(all[1])
                try click(all[3], modifiers: .shift)
                XCTAssertEqual(try selectedIndexes(), [1, 2, 3], label)
                XCTAssertEqual(try currentIndex(), 1, label)
                try click(all[0], modifiers: .command)
                XCTAssertEqual(try selectedIndexes(), [0, 1, 2, 3], label)
                XCTAssertEqual(try currentIndex(), 1, label)
            }
        }
    }
}
