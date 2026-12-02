//
//  PSMTabMultiSelectionTests.swift
//  iTerm2XCTests
//
//  Shift-clicking a tab selects every tab from the active tab through the
//  clicked one, and Cmd-clicking a tab adds it to the selection or takes it
//  out. Neither changes the active tab. A Shift-clicked range always includes
//  it, so later Shift-clicks move the far end of the range, but Cmd-clicking
//  it takes it out of the selection while it stays the tab on show. A click
//  without Shift or Cmd, or any other change of the active tab, ends the
//  selection. These tests drive the real -mouseDown:/-mouseUp: handlers on a
//  bar laid out from a real NSTabView.
//

import XCTest
@testable import iTerm2SharedARC

final class PSMTabMultiSelectionTests: XCTestCase {
    private var window: NSWindow!
    private var tabView: NSTabView!
    private var control: PSMTabBarControl!
    private var items: [NSTabViewItem] = []

    override func setUp() {
        super.setUp()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 400),
                          styleMask: [.titled],
                          backing: .buffered,
                          defer: false)
        window.contentView?.wantsLayer = true
        tabView = NSTabView(frame: NSRect(x: 0, y: 0, width: 1000, height: 376))
        tabView.tabViewType = .noTabsNoBorder
        control = PSMTabBarControl(frame: NSRect(x: 0, y: 376, width: 1000, height: 24))
        control.selectsTabsOnMouseDown = true
        // Cmd-click toggles only in the key window, and the test host has none.
        control.windowIsKeyForTesting = NSNumber(value: true)
        control.tabView = tabView
        tabView.delegate = control
        window.contentView?.addSubview(tabView)
        window.contentView?.addSubview(control)
        for i in 0..<5 {
            let item = NSTabViewItem(identifier: "tab \(i)" as NSString)
            item.label = "Tab \(i)"
            item.view = NSView()
            tabView.addTabViewItem(item)
            items.append(item)
        }
        control.updateWithoutAnimation()
    }

    override func tearDown() {
        items = []
        control = nil
        tabView = nil
        window = nil
        super.tearDown()
    }

    private func cell(for item: NSTabViewItem) -> PSMTabBarCell {
        let cells = control.cells().compactMap { $0 as? PSMTabBarCell }
        return cells.first { $0.representedObject as? NSTabViewItem === item && !$0.isTabGroupChip }!
    }

    // A complete click (down and up) in the middle of `item`'s tab. The keys in
    // `modifiers` are held for the whole click unless `upModifiers` says which
    // are still held when the button comes up.
    private func click(_ item: NSTabViewItem,
                       modifiers: NSEvent.ModifierFlags = [],
                       upModifiers: NSEvent.ModifierFlags? = nil,
                       clickCount: Int = 1) {
        control.updateWithoutAnimation()
        let frame = cell(for: item).frame
        XCTAssertFalse(frame.isEmpty, "\(item.label) has no frame to click")
        let location = control.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
        func event(_ type: NSEvent.EventType, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            return NSEvent.mouseEvent(with: type,
                                      location: location,
                                      modifierFlags: flags,
                                      timestamp: 0,
                                      windowNumber: window.windowNumber,
                                      context: nil,
                                      eventNumber: 0,
                                      clickCount: clickCount,
                                      pressure: 1)!
        }
        control.mouseDown(with: event(.leftMouseDown, modifiers))
        control.mouseUp(with: event(.leftMouseUp, upModifiers ?? modifiers))
    }

    private func shiftClick(_ item: NSTabViewItem) {
        click(item, modifiers: .shift)
    }

    private var selectedLabels: [String] {
        return control.multiSelectedTabViewItems.map { $0.label }
    }

    private var tintedLabels: [String] {
        control.updateWithoutAnimation()
        return control.multiSelectionTintedCells.compactMap { ($0.representedObject as? NSTabViewItem)?.label }
    }

    // MARK: - Making a range

    func testShiftClickSelectsRangeFromActiveTabAndKeepsTheActiveTab() {
        tabView.selectTabViewItem(items[1])
        shiftClick(items[3])
        XCTAssertEqual(selectedLabels, ["Tab 1", "Tab 2", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testShiftClickToTheLeftSelectsRangeInBarOrder() {
        tabView.selectTabViewItem(items[3])
        shiftClick(items[1])
        XCTAssertEqual(selectedLabels, ["Tab 1", "Tab 2", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[3])
    }

    func testLaterShiftClickRangesFromTheActiveTab() {
        tabView.selectTabViewItem(items[2])
        shiftClick(items[4])
        XCTAssertEqual(selectedLabels, ["Tab 2", "Tab 3", "Tab 4"])
        // The range now runs from the active tab (Tab 2), not from the last
        // Shift-clicked tab (Tab 4), to the newly clicked tab.
        shiftClick(items[0])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 1", "Tab 2"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[2])
    }

    func testShiftClickOnTheActiveTabSelectsOnlyIt() {
        tabView.selectTabViewItem(items[2])
        shiftClick(items[2])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[2])
    }

    func testShiftClickOnTheActiveTabEndsTheSelection() {
        tabView.selectTabViewItem(items[1])
        shiftClick(items[3])
        shiftClick(items[1])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testShiftClickWorksWhenTabsAreSelectedOnMouseUp() {
        control.selectsTabsOnMouseDown = false
        tabView.selectTabViewItem(items[0])
        shiftClick(items[2])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 1", "Tab 2"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testLettingGoOfShiftBeforeTheButtonStillExtendsTheSelection() {
        // Shift is read when the button goes down, whichever of mouse-down or
        // mouse-up selects the tab.
        for selectsOnMouseDown in [true, false] {
            control.selectsTabsOnMouseDown = selectsOnMouseDown
            click(items[0])
            click(items[2], modifiers: .shift, upModifiers: [])
            XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 1", "Tab 2"],
                           "selectsTabsOnMouseDown=\(selectsOnMouseDown)")
            XCTAssertTrue(tabView.selectedTabViewItem === items[0])
        }
    }

    // MARK: - Cmd-click

    private func cmdClick(_ item: NSTabViewItem) {
        click(item, modifiers: .command)
    }

    func testCmdClickAddsTabsOneByOneAndKeepsTheActiveTab() {
        for selectsOnMouseDown in [true, false] {
            control.selectsTabsOnMouseDown = selectsOnMouseDown
            click(items[0])
            cmdClick(items[2])
            XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2"], "selectsTabsOnMouseDown=\(selectsOnMouseDown)")
            XCTAssertTrue(tabView.selectedTabViewItem === items[0])
            cmdClick(items[4])
            XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2", "Tab 4"])
            XCTAssertTrue(tabView.selectedTabViewItem === items[0])
        }
    }

    func testCmdClickOnASelectedTabTakesItOut() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[1])
        cmdClick(items[3])
        cmdClick(items[1])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testCmdClickOnTheActiveTabTakesItOutButKeepsItOnShow() {
        for selectsOnMouseDown in [true, false] {
            control.selectsTabsOnMouseDown = selectsOnMouseDown
            click(items[0])
            cmdClick(items[2])
            cmdClick(items[4])
            cmdClick(items[0])
            XCTAssertEqual(selectedLabels, ["Tab 2", "Tab 4"], "selectsTabsOnMouseDown=\(selectsOnMouseDown)")
            XCTAssertTrue(tabView.selectedTabViewItem === items[0])
        }
    }

    func testCmdClickOnTheActiveTabPutsItBack() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdClick(items[4])
        cmdClick(items[0])
        cmdClick(items[0])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2", "Tab 4"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testTakingTheActiveTabOutOfATwoTabSelectionEndsIt() {
        tabView.selectTabViewItem(items[1])
        cmdClick(items[3])
        cmdClick(items[1])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testTakingOutAllButOneOtherTabEndsTheSelection() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdClick(items[4])
        cmdClick(items[0])
        cmdClick(items[4])
        XCTAssertEqual(selectedLabels, [])
        // A new selection starts from the active tab again.
        cmdClick(items[3])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testShiftClickAfterTheActiveTabWasTakenOutRangesFromIt() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdClick(items[4])
        cmdClick(items[0])
        shiftClick(items[3])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testPlainClickEndsASelectionWithoutTheActiveTab() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdClick(items[4])
        cmdClick(items[0])
        click(items[0])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testSwitchingTabsAnotherWayEndsASelectionWithoutTheActiveTab() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdClick(items[4])
        cmdClick(items[0])
        tabView.selectTabViewItem(items[2])
        XCTAssertEqual(selectedLabels, [])
    }

    func testCmdDoubleClickOnTheActiveTabOutsideTheSelectionLeavesItOut() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdClick(items[4])
        cmdClick(items[0])
        cmdDoubleClick(items[0])
        XCTAssertEqual(selectedLabels, ["Tab 2", "Tab 4"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    // MARK: - Tint

    func testASelectedActiveTabIsTinted() {
        tabView.selectTabViewItem(items[1])
        cmdClick(items[3])
        XCTAssertEqual(tintedLabels, ["Tab 1", "Tab 3"])
    }

    func testAnActiveTabLeftOutOfTheSelectionIsNotTinted() {
        tabView.selectTabViewItem(items[1])
        cmdClick(items[3])
        cmdClick(items[4])
        cmdClick(items[1])
        XCTAssertEqual(tintedLabels, ["Tab 3", "Tab 4"])
    }

    func testNothingIsTintedWithoutASelection() {
        tabView.selectTabViewItem(items[1])
        XCTAssertEqual(tintedLabels, [])
    }

    func testPuttingTheActiveTabBackTintsItAgain() {
        tabView.selectTabViewItem(items[1])
        cmdClick(items[3])
        cmdClick(items[4])
        cmdClick(items[1])
        XCTAssertEqual(tintedLabels, ["Tab 3", "Tab 4"])
        cmdClick(items[1])
        XCTAssertEqual(tintedLabels, ["Tab 1", "Tab 3", "Tab 4"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testTakingOutTheOtherTabsOneByOneEndsTheSelectionAndItsTint() {
        tabView.selectTabViewItem(items[1])
        cmdClick(items[3])
        cmdClick(items[4])
        cmdClick(items[3])
        XCTAssertEqual(selectedLabels, ["Tab 1", "Tab 4"])
        XCTAssertEqual(tintedLabels, ["Tab 1", "Tab 4"])
        cmdClick(items[4])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertEqual(tintedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testTakingOutAllButTheActiveTabEndsTheSelection() {
        tabView.selectTabViewItem(items[1])
        cmdClick(items[3])
        cmdClick(items[3])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testCmdClickOnTheActiveTabAloneChangesNothing() {
        tabView.selectTabViewItem(items[1])
        cmdClick(items[1])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testCmdClickAddsToAShiftClickedRange() {
        tabView.selectTabViewItem(items[0])
        shiftClick(items[1])
        cmdClick(items[3])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 1", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testShiftClickAfterCmdClickRangesFromTheActiveTab() {
        tabView.selectTabViewItem(items[1])
        cmdClick(items[4])
        shiftClick(items[3])
        // The range replaces the Cmd-clicked tabs.
        XCTAssertEqual(selectedLabels, ["Tab 1", "Tab 2", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testShiftClickToTheLeftAfterCmdClickReplacesTheCmdClickedTabs() {
        tabView.selectTabViewItem(items[2])
        cmdClick(items[4])
        shiftClick(items[0])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 1", "Tab 2"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[2])
    }

    func testCmdShiftClickIsAShiftClick() {
        tabView.selectTabViewItem(items[1])
        click(items[3], modifiers: [.command, .shift])
        XCTAssertEqual(selectedLabels, ["Tab 1", "Tab 2", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testCmdClickInABackgroundWindowJustSwitchesTabs() {
        // Cmd-click is how macOS clicks in a window without raising it.
        for selectsOnMouseDown in [true, false] {
            control.selectsTabsOnMouseDown = selectsOnMouseDown
            control.windowIsKeyForTesting = NSNumber(value: true)
            click(items[0])
            cmdClick(items[2])
            XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2"])
            control.windowIsKeyForTesting = NSNumber(value: false)
            cmdClick(items[4])
            XCTAssertEqual(selectedLabels, [], "selectsTabsOnMouseDown=\(selectsOnMouseDown)")
            XCTAssertTrue(tabView.selectedTabViewItem === items[4])
            cmdClick(items[1])
            XCTAssertEqual(selectedLabels, [])
            XCTAssertTrue(tabView.selectedTabViewItem === items[1])
        }
    }

    private func cmdDoubleClick(_ item: NSTabViewItem) {
        click(item, modifiers: .command, clickCount: 1)
        click(item, modifiers: .command, clickCount: 2)
    }

    func testCmdDoubleClickOnAnUnselectedTabLeavesTheSelectionAlone() {
        for selectsOnMouseDown in [true, false] {
            control.selectsTabsOnMouseDown = selectsOnMouseDown
            click(items[0])
            cmdClick(items[2])
            cmdDoubleClick(items[4])
            XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2"], "selectsTabsOnMouseDown=\(selectsOnMouseDown)")
            XCTAssertTrue(tabView.selectedTabViewItem === items[0])
        }
    }

    func testCmdDoubleClickOnASelectedTabLeavesTheSelectionAlone() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdClick(items[4])
        cmdDoubleClick(items[4])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2", "Tab 4"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testCmdDoubleClickOnTheActiveTabLeavesTheSelectionAlone() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdDoubleClick(items[0])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testLettingGoOfCmdBeforeTheSecondClickStillLeavesTheSelectionAlone() {
        // The first click of the double-click decides, so a second click
        // without Cmd still puts back what the first one toggled.
        for selectsOnMouseDown in [true, false] {
            control.selectsTabsOnMouseDown = selectsOnMouseDown
            click(items[0])
            cmdClick(items[2])
            click(items[4], modifiers: .command, clickCount: 1)
            XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2", "Tab 4"], "selectsTabsOnMouseDown=\(selectsOnMouseDown)")
            click(items[4], clickCount: 2)
            XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2"], "selectsTabsOnMouseDown=\(selectsOnMouseDown)")
            XCTAssertTrue(tabView.selectedTabViewItem === items[0])
        }
    }

    func testCmdDoubleClickWithoutASelectionLeavesTheActiveTab() {
        tabView.selectTabViewItem(items[1])
        cmdDoubleClick(items[3])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testPlainClickEndsACmdClickedSelection() {
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        click(items[1])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    // MARK: - Ending a range

    func testPlainClickOnAnotherSelectedTabEndsTheSelection() {
        tabView.selectTabViewItem(items[1])
        shiftClick(items[3])
        click(items[2])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[2])
    }

    func testPlainClickOnTheActiveTabEndsTheSelection() {
        // The tab view does not report re-selecting the active tab, so this is
        // ended by the click itself.
        tabView.selectTabViewItem(items[1])
        shiftClick(items[3])
        click(items[1])
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testSelectingATabAnotherWayEndsTheSelection() {
        tabView.selectTabViewItem(items[1])
        shiftClick(items[3])
        tabView.selectTabViewItem(items[0])
        XCTAssertEqual(selectedLabels, [])
    }

    func testAfterTheSelectionEndsTheNextShiftClickAnchorsAtTheActiveTab() {
        tabView.selectTabViewItem(items[0])
        shiftClick(items[1])
        click(items[3])
        shiftClick(items[4])
        XCTAssertEqual(selectedLabels, ["Tab 3", "Tab 4"])
    }

    func testSettingTheSelectionForTestsDropsTheShiftClickAnchor() throws {
        tabView.selectTabViewItem(items[0])
        shiftClick(items[2])
        control.multiSelectedTabViewItemsForTesting = [items[2], items[3]]
        // The next Shift-click runs from the active tab, not from where the
        // earlier Shift-click started.
        let active = tabView.indexOfTabViewItem(try XCTUnwrap(tabView.selectedTabViewItem))
        shiftClick(items[4])
        XCTAssertEqual(selectedLabels, (min(active, 4)...4).map { "Tab \($0)" })
    }

    func testMovingATabEndsTheSelection() {
        // Moving the active tab and moving one of the others behave the same.
        for moved in [3, 2] {
            tabView.selectTabViewItem(items[1])
            shiftClick(items[3])
            XCTAssertEqual(selectedLabels.count, 3)
            control.moveTab(at: tabView.indexOfTabViewItem(items[moved]), to: 4)
            XCTAssertEqual(selectedLabels, [], "moved Tab \(moved)")
            control.moveTab(at: 4, to: moved)
        }
    }

    func testClosingASelectedTabLeavesTheRestSelected() {
        tabView.selectTabViewItem(items[0])
        shiftClick(items[2])
        tabView.removeTabViewItem(items[1])
        control.updateWithoutAnimation()
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2"])
    }

    func testClearTabMultiSelection() {
        tabView.selectTabViewItem(items[1])
        shiftClick(items[3])
        control.clearTabMultiSelection()
        XCTAssertEqual(selectedLabels, [])
        XCTAssertTrue(tabView.selectedTabViewItem === items[1])
    }

    func testTestingHookSetsTheSelectionInBarOrder() {
        tabView.selectTabViewItem(items[0])
        control.multiSelectedTabViewItemsForTesting = [items[3], items[1]]
        XCTAssertEqual(selectedLabels, ["Tab 1", "Tab 3"])
        XCTAssertEqual(control.multiSelectedTabViewItemsForTesting.map { $0.label }, ["Tab 1", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    // MARK: - Hidden tabs

    func testRangeLeavesOutTabsHiddenInACollapsedGroup() {
        cell(for: items[1]).isCollapsedHidden = true
        cell(for: items[2]).isCollapsedHidden = true
        let range = control.selectableTabCells(from: cell(for: items[0]), to: cell(for: items[3]))
        XCTAssertEqual(range.map { ($0.representedObject as! NSTabViewItem).label }, ["Tab 0", "Tab 3"])
    }

    func testTabThatBecomesHiddenDropsOutOfTheSelection() {
        tabView.selectTabViewItem(items[0])
        shiftClick(items[2])
        cell(for: items[1]).isCollapsedHidden = true
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2"])
        // With only one tab left in view it is no longer a multiple selection.
        cell(for: items[0]).isCollapsedHidden = true
        XCTAssertEqual(selectedLabels, [])
    }

    func testCmdClickKeepsSelectedTabsThatAreInTheOverflowMenu() {
        // A bar that scrolls has no overflow menu.
        let savedScrollable = iTermPreferences.bool(forKey: kPreferenceKeyScrollableSideTabBar)
        iTermPreferences.setBool(false, forKey: kPreferenceKeyScrollableSideTabBar)
        defer { iTermPreferences.setBool(savedScrollable, forKey: kPreferenceKeyScrollableSideTabBar) }
        control.cellMinWidth = 100
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdClick(items[4])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2", "Tab 4"])
        // Narrow the bar until Tab 4 moves into the overflow menu.
        control.frame = NSRect(x: 0, y: 376, width: 400, height: 24)
        control.updateWithoutAnimation()
        let overflowed = items.map { cell(for: $0).isInOverflowMenu }
        XCTAssertEqual(Array(overflowed[0...2]), [false, false, false], "overflowed: \(overflowed)")
        XCTAssertTrue(overflowed[4], "overflowed: \(overflowed)")
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 2"])
        cmdClick(items[1])
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 1", "Tab 2"])
        // Tab 4 is still selected once it is back in view.
        control.frame = NSRect(x: 0, y: 376, width: 1000, height: 24)
        control.updateWithoutAnimation()
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 4"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])
    }

    func testATabInTheOverflowMenuIsTintedAgainOnceItIsBackInView() {
        let savedScrollable = iTermPreferences.bool(forKey: kPreferenceKeyScrollableSideTabBar)
        iTermPreferences.setBool(false, forKey: kPreferenceKeyScrollableSideTabBar)
        defer { iTermPreferences.setBool(savedScrollable, forKey: kPreferenceKeyScrollableSideTabBar) }
        control.cellMinWidth = 100
        tabView.selectTabViewItem(items[0])
        cmdClick(items[2])
        cmdClick(items[4])
        control.frame = NSRect(x: 0, y: 376, width: 400, height: 24)
        control.updateWithoutAnimation()
        XCTAssertTrue(cell(for: items[4]).isInOverflowMenu, "precondition")
        cmdClick(items[1])
        XCTAssertEqual(tintedLabels, ["Tab 0", "Tab 1", "Tab 2"])
        control.frame = NSRect(x: 0, y: 376, width: 1000, height: 24)
        control.updateWithoutAnimation()
        XCTAssertEqual(tintedLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 4"])
    }

    func testCollapsingAGroupDeselectsItsTabsForGood() {
        tabView.selectTabViewItem(items[0])
        shiftClick(items[3])
        let hidden = [items[1], items[2]]
        control.setTabGroupCollapsedFlags([NSNumber(value: true), NSNumber(value: true)], for: hidden)
        control.updateWithoutAnimation()
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 3"])
        // Expanding the group shows its tabs again but does not reselect them.
        control.setTabGroupCollapsedFlags([NSNumber(value: false), NSNumber(value: false)], for: hidden)
        control.updateWithoutAnimation()
        XCTAssertEqual(selectedLabels, ["Tab 0", "Tab 3"])
    }

    func testRangeIsEmptyForACellNotInTheBar() {
        let stranger = PSMTabBarCell(controlView: control)!
        XCTAssertEqual(control.selectableTabCells(from: cell(for: items[0]), to: stranger).count, 0)
    }
}
