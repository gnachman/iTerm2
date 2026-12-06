//
//  TabMultiSelectionWindowTests.swift
//  ModernTests
//
//  The tab selection in a real terminal window: switching tabs with the
//  keyboard ends it, closing a selected tab keeps the rest, dragging a tab
//  ends it, and the “Select tabs on mouse-down?” setting reaches new windows
//  without changing what Cmd- and Shift-click do, and a Cmd-double-click
//  edits the tab's title without switching to it or ending the selection.
//  These drive the real tab bar of a terminal window with NSEvents.
//

import XCTest
@testable import iTerm2SharedARC

final class TabMultiSelectionWindowTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture?
    private var otherFixture: TerminalWindowTestFixture?
    private var dragDriver: FakeTabDragSessionDriver?
    private var savedDragDriver: PSMTabDragSessionDriver?
    private var appWasActive = false

    override func setUp() {
        super.setUp()
        appWasActive = NSApp.isActive
        fixture = makeFixture()
    }

    override func tearDown() {
        if let window = fixture?.window, let sheet = window.attachedSheet {
            window.endSheet(sheet, returnCode: .alertSecondButtonReturn)
        }
        if dragDriver != nil {
            PSMTabDragAssistant.shared().finishDrag()
            PSMTabDragAssistant.shared().dragSessionDriver = savedDragDriver
            savedDragDriver = nil
            dragDriver = nil
        }
        otherFixture?.close()
        otherFixture = nil
        fixture?.close()
        fixture = nil
        // Editing a tab's title activates the app. Not conditional on
        // NSApp.isActive: an activation a test asked for may not have been
        // handled yet, and would land during the next test.
        if !appWasActive {
            NSApp.deactivate()
        }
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
        return try location(of: tab, overridingKeyStatus: true)
    }

    private func location(of tab: PTYTab, overridingKeyStatus: Bool) throws -> NSPoint {
        let bar = overridingKeyStatus ? try tabBar() : try XCTUnwrap(terminal().tabBarControl())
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

    // A double-click: a click, then a second one with a click count of 2.
    private func doubleClick(_ tab: PTYTab,
                             firstModifiers: NSEvent.ModifierFlags,
                             secondModifiers: NSEvent.ModifierFlags) throws {
        try click(tab, modifiers: firstModifiers)
        try click(tab, modifiers: secondModifiers, clickCount: 2)
    }

    // The text field of the open Set Tab Title sheet.
    private func titleSheetField() throws -> NSTextField {
        let window = try XCTUnwrap(fixture?.window)
        let sheet = try XCTUnwrap(window.attachedSheet, "No title sheet is open")
        func editableField(in view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.isEditable {
                return field
            }
            return view.subviews.lazy.compactMap { editableField(in: $0) }.first
        }
        let contentView = try XCTUnwrap(sheet.contentView)
        return try XCTUnwrap(editableField(in: contentView), "The title sheet has no text field")
    }

    // Press OK (or Cancel) on the open Set Tab Title sheet.
    private func endTitleSheet(_ returnCode: NSApplication.ModalResponse) throws {
        let window = try XCTUnwrap(fixture?.window)
        let sheet = try XCTUnwrap(window.attachedSheet, "No title sheet is open")
        window.endSheet(sheet, returnCode: returnCode)
        // iTermWarning runs its completion on a later pass of the main queue,
        // once the sheet is gone. The main queue is FIFO, so this block runs
        // after it.
        let completionRan = expectation(description: "Title sheet completion ran")
        DispatchQueue.main.async {
            completionRan.fulfill()
        }
        wait(for: [completionRan], timeout: 10)
    }

    private func titleOverride(of tab: PTYTab) -> String? {
        return tab.titleOverride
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

    // The same clicks delivered through the window, as AppKit delivers a
    // user's: -[NSWindow sendEvent:] hit-tests them and sends the mouse-up to
    // the view that took the mouse-down. Each Cmd-click toggles its tab once,
    // and the tab on show doesn't change even while the button is down.
    func testClicksThroughTheWindowToggleOncePerCmdClickWithoutSwitchingTabs() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        for selectsOnMouseDown in [true, false] {
            try withAdvancedSetting("SelectsTabsOnMouseDown", selectsOnMouseDown) {
                fixture?.close()
                let fixture = makeFixture()
                self.fixture = fixture
                XCTAssertEqual(try tabBar().selectsTabsOnMouseDown, selectsOnMouseDown)
                let label = "selectsTabsOnMouseDown=\(selectsOnMouseDown)"
                let all = try tabs()
                let first = try location(of: all[0])
                fixture.mouse.click(at: first)
                XCTAssertEqual(try currentIndex(), 0, label)

                let steps: [(tab: Int, modifiers: NSEvent.ModifierFlags, selection: [Int])] = [
                    (2, .command, [0, 2]),
                    (3, .command, [0, 2, 3]),
                    (2, .command, [0, 3]),
                    (2, .shift, [0, 1, 2]),
                ]
                for step in steps {
                    let stepLabel = "\(label), \(step.modifiers == .command ? "Cmd" : "Shift")-click tab \(step.tab)"
                    let point = try location(of: all[step.tab])
                    fixture.mouse.down(at: point, modifiers: step.modifiers)
                    XCTAssertEqual(try currentIndex(), 0, "\(stepLabel), button down")
                    fixture.mouse.up(at: point, modifiers: step.modifiers)
                    XCTAssertEqual(try selectedIndexes(), step.selection, stepLabel)
                    XCTAssertEqual(try currentIndex(), 0, stepLabel)
                }
            }
        }
    }

    // MARK: - A window that isn't key

    // Cmd-click in a window that isn't key is how macOS clicks without
    // bringing the window forward, so it just switches tabs. This uses the
    // window's real key status (no testing override): the test host is never
    // the active app, so none of its windows is key. The click goes through
    // -[NSApplication sendEvent:], which routes it by window number as it does
    // a user's click.
    func testCmdClickInAWindowBehindAnotherSwitchesTabsAndLeavesItBehind() throws {
        try OnscreenTestGate.skipUnlessEnabled()
        let back = try XCTUnwrap(fixture)
        let front = makeFixture()
        otherFixture = front
        XCTAssertFalse(back.window.isKeyWindow, "precondition")
        XCTAssertTrue(isInFront(front.window, of: back.window), "precondition")
        let bar = try XCTUnwrap(back.terminal.tabBarControl())
        bar.windowIsKeyForTesting = nil
        let all = try tabs()
        let start = try XCTUnwrap(currentIndex())
        let target = (start + 2) % all.count

        let point = try location(of: all[target], overridingKeyStatus: false)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSApp.sendEvent(try event(type, at: point, modifiers: .command, clickCount: 1))
        }

        XCTAssertEqual(try currentIndex(), target, "the Cmd-clicked tab becomes active")
        XCTAssertEqual(bar.multiSelectedTabViewItems.count, 0, "nothing is selected")
        XCTAssertFalse(back.window.isKeyWindow)
        XCTAssertTrue(isInFront(front.window, of: back.window), "the window stays behind")
    }

    private func isInFront(_ window: NSWindow, of other: NSWindow) -> Bool {
        let ordered = NSApp.orderedWindows
        guard let a = ordered.firstIndex(where: { $0 === window }),
              let b = ordered.firstIndex(where: { $0 === other }) else {
            return false
        }
        return a < b
    }

    // MARK: - Cmd-double-click

    func testCmdDoubleClickKeepsTheSelectionAndTheTabOnShow() throws {
        try withAdvancedSetting("DoubleClickTabToEdit", false) {
            // Letting go of Cmd before the second click makes no difference:
            // the first click decides.
            for secondModifiers: NSEvent.ModifierFlags in [.command, []] {
                let label = "second click with \(secondModifiers.isEmpty ? "no modifiers" : "Cmd")"
                let all = try tabs()
                try cmdSelect([3], active: 1)
                XCTAssertEqual(try selectedIndexes(), [1, 3], "precondition, \(label)")
                try doubleClick(all[3], firstModifiers: .command, secondModifiers: secondModifiers)
                XCTAssertEqual(try selectedIndexes(), [1, 3], label)
                XCTAssertEqual(try currentIndex(), 1, label)
            }
        }
    }

    func testCmdDoubleClickEditsTheDoubleClickedTabsTitleInPlace() throws {
        try withAdvancedSetting("DoubleClickTabToEdit", true) {
            let all = try tabs()
            all[1].titleOverride = "one"
            all[3].titleOverride = "three"
            try cmdSelect([3], active: 1)
            try doubleClick(all[3], firstModifiers: .command, secondModifiers: [])
            XCTAssertEqual(try selectedIndexes(), [1, 3])
            XCTAssertEqual(try currentIndex(), 1)

            let field = try titleSheetField()
            XCTAssertEqual(field.stringValue, "three")
            field.stringValue = "renamed"
            try endTitleSheet(.alertFirstButtonReturn)
            XCTAssertEqual(titleOverride(of: all[3]), "renamed")
            XCTAssertEqual(titleOverride(of: all[1]), "one")
            XCTAssertEqual(try selectedIndexes(), [1, 3])
            XCTAssertEqual(try currentIndex(), 1)
        }
    }

    func testPlainDoubleClickSwitchesToTheTabAndEditsItsTitle() throws {
        try withAdvancedSetting("DoubleClickTabToEdit", true) {
            let all = try tabs()
            all[2].titleOverride = "two"
            try cmdSelect([3], active: 1)
            try doubleClick(all[2], firstModifiers: [], secondModifiers: [])
            XCTAssertEqual(try selectedIndexes(), [])
            XCTAssertEqual(try currentIndex(), 2)

            let field = try titleSheetField()
            XCTAssertEqual(field.stringValue, "two")
            field.stringValue = "renamed"
            try endTitleSheet(.alertFirstButtonReturn)
            XCTAssertEqual(titleOverride(of: all[2]), "renamed")
        }
    }
}
