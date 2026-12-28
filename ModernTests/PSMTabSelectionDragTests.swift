//
//  PSMTabSelectionDragTests.swift
//  iTerm2XCTests
//
//  Dragging a tab in a multiple selection takes every selected tab along. The
//  drag runs like a group drag: one drop slot as long as all the selected tabs
//  stands in for them, and on a drop the bar puts each tab back where it was
//  before telling its delegate where they went. The delegate moves them, next
//  to each other, before the tab the slot was in front of, or to a new window
//  when they're dropped outside any bar. These tests drive the real mouse
//  handlers and drag assistant on a bar laid out from a real NSTabView, with a
//  fake drag session so no real one starts.
//

import XCTest
@testable import iTerm2SharedARC

/// Records what the bar asks of its delegate during a drag.
private final class RecordingTabBarDelegate: NSObject, PSMTabBarControlDelegate {
    var droppedItems: [NSTabViewItem]?
    var dropAnchor: NSTabViewItem?
    var joinedGroupID: String?
    weak var dropTabBar: PSMTabBarControl?
    var tornOffItems: [NSTabViewItem]?
    var tearOffPoint: NSPoint?
    /// The source's tab on show when the tabs were handed over.
    var shownWhenHandedOver: NSTabViewItem?
    /// Whether tabs dropped outside every bar may make a new window.
    var allowsNewWindow = true
    /// Whether a drag on a selected tab may take the whole selection.
    var allowsSelectionDrag = true

    func tabView(_ tabView: NSTabView, updateStateFor tabViewItem: NSTabViewItem) {
    }

    // Optional, but the bar calls these without checking.
    func tabViewShouldAllowDrag(onAddTabButton tabView: NSTabView) -> Bool { false }
    func tabViewShowsRichTabContent(_ tabView: NSTabView) -> Bool { false }
    func tabViewShouldDragWindow(_ tabView: NSTabView, event: NSEvent) -> Bool { false }
    func tabViewPointerDidReleaseTabBar(_ tabView: NSTabView) {}
    // A bar too narrow for its tabs asks for this while it builds its overflow
    // menu. Nil gives every option its default.
    func tabView(_ tabView: PSMTabBarControl, valueOfOption option: PSMTabBarControlOptionKey) -> Any? { nil }

    func tabView(_ tabView: NSTabView, shouldDrag tabViewItem: NSTabViewItem, fromTabBar tabBarControl: PSMTabBarControl) -> Bool {
        return true
    }

    func tabView(_ aTabView: NSTabView,
                 shouldDragTabViewItems items: [NSTabViewItem],
                 fromTabBar tabBarControl: PSMTabBarControl) -> Bool {
        return allowsSelectionDrag
    }

    func tabView(_ aTabView: NSTabView,
                 shouldDrop tabViewItem: NSTabViewItem,
                 inTabBar tabBarControl: PSMTabBarControl?,
                 moveSourceWindow: UnsafeMutablePointer<ObjCBool>?) -> Bool {
        return tabBarControl != nil || allowsNewWindow
    }

    func tabView(_ aTabView: NSTabView, newTabBarForDraggedTabViewItem tabViewItem: NSTabViewItem, at point: NSPoint) -> PSMTabBarControl? {
        return nil
    }

    func tabViewDragShouldExitWindow(_ tabView: NSTabView) -> Bool {
        return false
    }

    func tabView(_ aTabView: NSTabView,
                 dropTabViewItems items: [NSTabViewItem],
                 inTabBar destTabBar: PSMTabBarControl,
                 beforeTabViewItem anchor: NSTabViewItem?,
                 joiningGroupWithID groupID: String?) {
        droppedItems = items
        joinedGroupID = groupID
        shownWhenHandedOver = aTabView.selectedTabViewItem
        dropAnchor = anchor
        dropTabBar = destTabBar
    }

    func tabView(_ aTabView: NSTabView,
                 tearOffTabViewItems items: [NSTabViewItem],
                 atScreenPoint screenPoint: NSPoint) {
        tornOffItems = items
        shownWhenHandedOver = aTabView.selectedTabViewItem
        tearOffPoint = screenPoint
    }
}

/// A window that keeps whatever frame it is given. A snap-back orders the
/// source window front, and AppKit fits a window that comes on screen into
/// the screen's visible area, which starts above the Dock. That would move a
/// window at the bottom of the screen by however tall the Dock is just then,
/// so tests that compare frames would depend on the machine's screen layout.
private final class UnconstrainedWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        return frameRect
    }
}

final class PSMTabSelectionDragTests: XCTestCase {
    private var window: NSWindow!
    private var tabView: NSTabView!
    private var control: PSMTabBarControl!
    private var delegate: RecordingTabBarDelegate!
    private var items: [NSTabViewItem] = []
    private var dragDriver: FakeTabDragSessionDriver!
    private var savedDragDriver: PSMTabDragSessionDriver!

    private var assistant: PSMTabDragAssistant {
        return PSMTabDragAssistant.shared()
    }

    override func setUp() {
        super.setUp()
        // Never let a test arm a real NSDraggingSession (see PSMTabGroupDragTests).
        savedDragDriver = PSMTabDragAssistant.shared().dragSessionDriver
        dragDriver = FakeTabDragSessionDriver()
        PSMTabDragAssistant.shared().dragSessionDriver = dragDriver

        window = UnconstrainedWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 400),
                                     styleMask: [.titled],
                                     backing: .buffered,
                                     defer: false)
        window.contentView?.wantsLayer = true
        tabView = NSTabView(frame: NSRect(x: 0, y: 0, width: 1000, height: 376))
        tabView.tabViewType = .noTabsNoBorder
        control = PSMTabBarControl(frame: NSRect(x: 0, y: 376, width: 1000, height: 24))
        control.selectsTabsOnMouseDown = true
        control.tabView = tabView
        tabView.delegate = control
        delegate = RecordingTabBarDelegate()
        control.delegate = delegate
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
        // A failed test mustn't leave a drag going into the next one.
        assistant.finishDrag()
        PSMTabDragAssistant.shared().dragSessionDriver = savedDragDriver
        savedDragDriver = nil
        dragDriver = nil
        items = []
        control = nil
        delegate = nil
        tabView = nil
        window = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private var tabCells: [PSMTabBarCell] {
        return control.cells().compactMap { $0 as? PSMTabBarCell }.filter {
            !$0.isPlaceholder && !$0.isTabGroupChip
        }
    }

    private var barLabels: [String] {
        return tabCells.compactMap { ($0.representedObject as? NSTabViewItem)?.label }
    }

    private func cell(for item: NSTabViewItem) -> PSMTabBarCell {
        return tabCells.first { $0.representedObject as? NSTabViewItem === item }!
    }

    private func select(_ indexes: [Int], showing active: Int) {
        tabView.selectTabViewItem(items[active])
        control.multiSelectedTabViewItemsForTesting = indexes.map { items[$0] }
        XCTAssertEqual(control.multiSelectedTabViewItems.count, indexes.count, "precondition")
    }

    private func event(_ type: NSEvent.EventType, at location: NSPoint) -> NSEvent {
        return NSEvent.mouseEvent(with: type,
                                  location: location,
                                  modifierFlags: [],
                                  timestamp: 0,
                                  windowNumber: window.windowNumber,
                                  context: nil,
                                  eventNumber: 0,
                                  clickCount: 1,
                                  pressure: 1)!
    }

    private func pressPoint(_ item: NSTabViewItem) -> NSPoint {
        control.updateWithoutAnimation()
        let frame = cell(for: item).frame
        return control.convert(NSPoint(x: frame.midX, y: frame.midY), to: nil)
    }

    /// Press `item` and drag far enough to start a drag, through the bar's own
    /// mouse handlers.
    private func startDrag(on item: NSTabViewItem) {
        let start = pressPoint(item)
        control.mouseDown(with: event(.leftMouseDown, at: start))
        // The first drag event records where the drag starts; the next one
        // moves far enough to begin it, along the bar.
        let vertical = (control.orientation == .verticalOrientation)
        let next = vertical ? NSPoint(x: start.x, y: start.y - 40) : NSPoint(x: start.x + 40, y: start.y)
        control.mouseDragged(with: event(.leftMouseDragged, at: start))
        control.mouseDragged(with: event(.leftMouseDragged, at: next))
    }

    /// Put the bar down the left side of the window.
    private func makeBarVertical() {
        control.frame = NSRect(x: 0, y: 0, width: 200, height: 400)
        tabView.frame = NSRect(x: 200, y: 0, width: 800, height: 400)
        control.orientation = .verticalOrientation
        // The style keeps its own copy of the orientation, which the app's bar
        // subclass sets (iTermTabBarControlView).
        control.style.orientation = .verticalOrientation
        control.updateWithoutAnimation()
    }

    /// Move the pointer to `y` in the bar's (flipped) coordinates in steps, as
    /// a drag would, laying the bar out after each.
    private func movePointerInVerticalBar(from fromY: CGFloat, to toY: CGFloat) {
        for i in 1...20 {
            let y = fromY + (toY - fromY) * CGFloat(i) / 20
            assistant.setCurrentMouseLoc(NSPoint(x: 100, y: y))
            assistant.calculateDragAnimation(forTabBar: control)
        }
    }

    // MARK: - Pressing a selected tab

    func testPressingASelectedTabKeepsTheSelectionUntilTheMouseComesUp() {
        select([1, 3], showing: 0)
        let point = pressPoint(items[3])
        control.mouseDown(with: event(.leftMouseDown, at: point))
        XCTAssertEqual(control.multiSelectedTabViewItems.map { $0.label }, ["Tab 1", "Tab 3"])
        XCTAssertTrue(tabView.selectedTabViewItem === items[0])

        // Without a drag, it's a plain click on the way up.
        control.mouseUp(with: event(.leftMouseUp, at: point))
        XCTAssertEqual(control.multiSelectedTabViewItems.count, 0)
        XCTAssertTrue(tabView.selectedTabViewItem === items[3])
    }

    // MARK: - Starting

    func testDraggingASelectedTabDragsTheWholeSelection() {
        select([1, 3], showing: 0)
        startDrag(on: items[3])

        XCTAssertTrue(assistant.isDragging())
        XCTAssertTrue(assistant.isDraggingSelectedTabs())
        XCTAssertFalse(assistant.isDraggingTabGroup())
        XCTAssertEqual(dragDriver.startedSessionCount, 1)
        // Both selected tabs left the bar, and one slot as long as both of
        // them stands in for them.
        XCTAssertEqual(barLabels, ["Tab 0", "Tab 2", "Tab 4"])
        let target = assistant.targetCell()
        XCTAssertTrue(target?.isPlaceholder ?? false)
        XCTAssertGreaterThan(target?.frame.width ?? 0, 1.5 * cell(for: items[0]).frame.width)
        XCTAssertEqual(control.multiSelectedTabViewItems.count, 0, "a drag ends the selection")
    }

    /// The type on the dragging item's pasteboard item, if any.
    private func draggedString(forType type: String) -> String? {
        let item = dragDriver.lastDraggingItems.first?.item as? NSPasteboardItem
        return item?.string(forType: NSPasteboard.PasteboardType(type))
    }

    func testASelectionDragIsMarkedOnThePasteboard() {
        // So a session pane, which can take only one tab, refuses it.
        select([1, 3], showing: 0)
        startDrag(on: items[3])

        XCTAssertEqual(draggedString(forType: PSMTabDragIsSelectionPasteboardType), "2")
        XCTAssertNil(draggedString(forType: PSMTabDragIsGroupPasteboardType))
        XCTAssertNotNil(draggedString(forType: "com.iterm2.psm.controlitem"))
    }

    func testASingleTabDragIsNotMarkedAsASelection() {
        select([1, 3], showing: 0)
        startDrag(on: items[2])

        XCTAssertNil(draggedString(forType: PSMTabDragIsSelectionPasteboardType))
        XCTAssertNotNil(draggedString(forType: "com.iterm2.psm.controlitem"))
    }

    func testDraggingAnUnselectedTabDragsOnlyIt() {
        select([1, 3], showing: 0)
        startDrag(on: items[2])

        XCTAssertTrue(assistant.isDragging())
        XCTAssertFalse(assistant.isDraggingSelectedTabs())
        XCTAssertEqual(barLabels, ["Tab 0", "Tab 1", "Tab 3", "Tab 4"])
    }

    func testASelectionWithAPinnedTabDragsOnlyThePressedTab() {
        control.setIsPinned(true, for: items[0])
        control.updateWithoutAnimation()
        select([0, 2], showing: 1)
        startDrag(on: items[2])

        XCTAssertTrue(assistant.isDragging())
        XCTAssertFalse(assistant.isDraggingSelectedTabs())
    }

    func testASelectionTheDelegateWontMoveDragsOnlyThePressedTab() {
        delegate.allowsSelectionDrag = false
        select([1, 3], showing: 0)
        startDrag(on: items[3])

        XCTAssertTrue(assistant.isDragging())
        XCTAssertFalse(assistant.isDraggingSelectedTabs())
        XCTAssertEqual(barLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 4"])
    }

    // MARK: - Ending

    func testDroppingEveryTabOutsideAnyBarMovesTheWindow() {
        let before = window.frame
        select([0, 1, 2, 3, 4], showing: 0)
        startDrag(on: items[2])
        assistant.setDestinationTabBar(nil)
        assistant.draggedImageEnded(at: NSPoint(x: 300, y: 300), operation: [])

        // A new window would leave this one empty, so this one moves instead.
        XCTAssertNil(delegate.tornOffItems)
        XCTAssertNil(delegate.droppedItems)
        XCTAssertNotEqual(window.frame.origin, before.origin)
        XCTAssertEqual(window.frame.size, before.size)
        XCTAssertEqual(barLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 3", "Tab 4"])
        XCTAssertFalse(assistant.isDragging())
    }

    func testDroppingEveryTabOutsideAnyBarSnapsBackWhereNewWindowsArentAllowed() {
        delegate.allowsNewWindow = false
        let before = window.frame
        select([0, 1, 2, 3, 4], showing: 0)
        startDrag(on: items[2])
        assistant.setDestinationTabBar(nil)
        assistant.draggedImageEnded(at: NSPoint(x: 300, y: 300), operation: [])

        XCTAssertNil(delegate.tornOffItems)
        XCTAssertEqual(window.frame, before)
        XCTAssertEqual(barLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 3", "Tab 4"])
    }

    func testASnapBackPutsEachTabBackWhereItWas() {
        delegate.allowsNewWindow = false
        select([1, 3], showing: 0)
        startDrag(on: items[3])
        // Dropped outside every bar where a new window isn't allowed.
        assistant.setDestinationTabBar(nil)
        assistant.draggedImageEnded(at: NSPoint(x: 300, y: 300), operation: [])

        XCTAssertEqual(barLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 3", "Tab 4"])
        XCTAssertNil(delegate.droppedItems)
        XCTAssertNil(delegate.tornOffItems)
    }

    func testDroppingInTheBarHandsTheTabsAndTheirAnchorToTheDelegate() {
        select([1, 3], showing: 0)
        startDrag(on: items[3])
        // Dropped on the slot the drag started from, which is where the
        // pressed tab was: before Tab 4.
        assistant.performDragOperation(nil)

        XCTAssertEqual(delegate.droppedItems?.map { $0.label }, ["Tab 1", "Tab 3"])
        XCTAssertTrue(delegate.dropAnchor === items[4])
        XCTAssertTrue(delegate.dropTabBar === control)
        // The bar is as it was until the delegate moves the tabs.
        XCTAssertEqual(barLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 3", "Tab 4"])
        XCTAssertFalse(assistant.isDragging())
        XCTAssertFalse(assistant.isDraggingSelectedTabs())
    }

    func testDroppingOutsideAnyBarTearsTheTabsOff() {
        select([1, 3], showing: 0)
        startDrag(on: items[3])
        assistant.setDestinationTabBar(nil)
        assistant.draggedImageEnded(at: NSPoint(x: 300, y: 300), operation: [])

        XCTAssertEqual(delegate.tornOffItems?.map { $0.label }, ["Tab 1", "Tab 3"])
        XCTAssertNotNil(delegate.tearOffPoint)
        XCTAssertNil(delegate.droppedItems)
        XCTAssertEqual(barLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 3", "Tab 4"])
        XCTAssertFalse(assistant.isDragging())
    }

    // MARK: - Groups

    /// Put the tabs at `indexes` in group `groupID`, and the rest in none.
    private func group(_ indexes: [Int], as groupID: String) {
        control.setTabGroupIdentifiers(items.indices.map { indexes.contains($0) ? groupID as Any : NSNull() },
                                       for: items)
        control.updateWithoutAnimation()
    }

    func testASelectionDroppedInsideAGroupJoinsIt() {
        // The slot the drag starts from is inside the pressed tab's group.
        group([1, 2, 3], as: "G")
        select([2, 4], showing: 0)
        startDrag(on: items[2])
        assistant.performDragOperation(nil)

        XCTAssertEqual(delegate.droppedItems?.map { $0.label }, ["Tab 2", "Tab 4"])
        XCTAssertEqual(delegate.joinedGroupID, "G")
    }

    func testASelectionDroppedOutsideEveryGroupJoinsNone() {
        group([1, 2], as: "G")
        select([0, 4], showing: 0)
        startDrag(on: items[4])
        assistant.performDragOperation(nil)

        XCTAssertNotNil(delegate.droppedItems)
        XCTAssertNil(delegate.joinedGroupID)
    }

    /// The bar's cells while a drag runs, chips skipped.
    private var cellsWithoutChips: [PSMTabBarCell] {
        return control.cells().compactMap { $0 as? PSMTabBarCell }.filter { !$0.isTabGroupChip }
    }

    /// The slot the drag started from, which carries the pressed tab's group.
    private func originSlot(inGroup groupID: String) throws -> PSMTabBarCell {
        return try XCTUnwrap(cellsWithoutChips.first { $0.isPlaceholder && $0.tabGroupIdentifier == groupID })
    }

    func testAPressedTabAtTheEndOfItsGroupLeavesASlotJustOutsideIt() throws {
        // [Tab 0, Tab 1] are G. Dragging Tab 1 with Tab 2 must leave a slot
        // between the group and Tab 3, where Tab 2 already was, as dragging
        // Tab 1 alone would.
        group([0, 1], as: "G")
        select([1, 2], showing: 0)
        startDrag(on: items[1])
        let cells = cellsWithoutChips
        let i = try XCTUnwrap(cells.firstIndex { $0 === (try? originSlot(inGroup: "G")) })
        let outside = cells[i + 1]
        XCTAssertTrue(outside.isPlaceholder, "a slot just after the group")
        XCTAssertNil(outside.tabGroupIdentifier)
        XCTAssertTrue(cells[i + 2].representedObject as? NSTabViewItem === items[3])

        assistant.setTargetCell(outside)
        assistant.performDragOperation(nil)

        XCTAssertEqual(delegate.droppedItems?.map { $0.label }, ["Tab 1", "Tab 2"])
        XCTAssertNil(delegate.joinedGroupID, "dropped just outside the group")
        XCTAssertTrue(delegate.dropAnchor === items[3])
    }

    func testAPressedTabAtTheStartOfItsGroupLeavesASlotJustOutsideIt() throws {
        // [Tab 2, Tab 3] are G. Dragging Tab 2 with Tab 0 must leave a slot
        // just before the group.
        group([2, 3], as: "G")
        select([0, 2], showing: 0)
        startDrag(on: items[2])
        // [… Tab 1, slot, chip G, front slot, origin slot G, Tab 3 …]: the slot
        // before the chip is outside the group. The front slot after the chip
        // is inside it.
        let cells = control.cells().compactMap { $0 as? PSMTabBarCell }
        let chip = try XCTUnwrap(cells.firstIndex { $0.isTabGroupChip && $0.tabGroupIdentifier == "G" })
        let before = cells[chip - 1]
        XCTAssertTrue(before.isPlaceholder, "a slot just before the group")
        XCTAssertNil(before.tabGroupIdentifier)
        XCTAssertTrue(cells[chip - 2].representedObject as? NSTabViewItem === items[1])

        assistant.setTargetCell(before)
        assistant.performDragOperation(nil)

        XCTAssertNil(delegate.joinedGroupID, "dropped just outside the group")
        XCTAssertTrue(delegate.dropAnchor === items[3], "anchor was \(delegate.dropAnchor?.label ?? "the end")")
    }

    func testASelectionDroppedAtTheEndOfAGroupJoinsIt() {
        group([0, 1], as: "G")
        let startX = cell(for: items[3]).frame.midX
        // Over the trailing half of the group's last tab.
        let endX = cell(for: items[1]).frame.maxX - 8
        select([3, 4], showing: 0)
        startDrag(on: items[3])
        for i in 1...20 {
            assistant.setCurrentMouseLoc(NSPoint(x: startX + (endX - startX) * CGFloat(i) / 20, y: 12))
            assistant.calculateDragAnimation(forTabBar: control)
        }
        assistant.performDragOperation(nil)

        XCTAssertEqual(delegate.droppedItems?.map { $0.label }, ["Tab 3", "Tab 4"])
        XCTAssertEqual(delegate.joinedGroupID, "G")
        XCTAssertTrue(delegate.dropAnchor === items[2], "anchor was \(delegate.dropAnchor?.label ?? "the end")")
    }

    // MARK: - The tab on show

    // While the drag is out of the source bar, the bar shows a tab that isn't
    // leaving. The dragged tab that was on show before is shown again when the
    // tabs are handed over, so it stays on show where they land.

    func testADroppedSelectionHandsOverWithItsTabOnShow() {
        select([1, 3], showing: 3)
        startDrag(on: items[1])
        tabView.selectTabViewItem(items[2])
        assistant.performDragOperation(nil)

        XCTAssertTrue(delegate.shownWhenHandedOver === items[3])
    }

    func testATornOffSelectionHandsOverWithItsTabOnShow() {
        select([1, 3], showing: 3)
        startDrag(on: items[1])
        tabView.selectTabViewItem(items[2])
        assistant.setDestinationTabBar(nil)
        assistant.draggedImageEnded(at: NSPoint(x: 300, y: 300), operation: [])

        XCTAssertTrue(delegate.shownWhenHandedOver === items[3])
    }

    func testASnapBackShowsTheTabThatWasOnShow() {
        delegate.allowsNewWindow = false
        select([1, 3], showing: 3)
        startDrag(on: items[1])
        tabView.selectTabViewItem(items[2])
        assistant.setDestinationTabBar(nil)
        assistant.draggedImageEnded(at: NSPoint(x: 300, y: 300), operation: [])

        XCTAssertTrue(tabView.selectedTabViewItem === items[3])
    }

    func testATabOnShowThatStaysIsNotShownAgain() {
        select([1, 3], showing: 0)
        startDrag(on: items[1])
        tabView.selectTabViewItem(items[2])
        assistant.performDragOperation(nil)

        XCTAssertTrue(delegate.shownWhenHandedOver === items[2])
    }

    // MARK: - A vertical bar

    func testInAVerticalBarTheSlotIsWhereThePressedTabWasAndAsTallAsTheSelection() {
        makeBarVertical()
        let pressedFrame = cell(for: items[3]).frame
        let rowHeight = cell(for: items[0]).frame.height
        select([1, 3], showing: 0)
        startDrag(on: items[3])

        XCTAssertEqual(barLabels, ["Tab 0", "Tab 2", "Tab 4"])
        let target = assistant.targetCell()
        XCTAssertTrue(target?.isPlaceholder ?? false)
        XCTAssertGreaterThan(target?.frame.height ?? 0, 1.5 * rowHeight)
        XCTAssertLessThan(target?.frame.width ?? .infinity, 1.5 * pressedFrame.width)
        // Right after Tab 2, where Tab 3 was.
        let cells = control.cells().compactMap { $0 as? PSMTabBarCell }.filter { !$0.isTabGroupChip }
        let slotIndex = cells.firstIndex { $0 === target }
        let tab2Index = cells.firstIndex { $0.representedObject as? NSTabViewItem === items[2] }
        XCTAssertNotNil(slotIndex)
        XCTAssertNotNil(tab2Index)
        if let slotIndex, let tab2Index {
            XCTAssertEqual(slotIndex, tab2Index + 1)
        }
    }

    func testInAVerticalBarDroppingAtTheTopAnchorsBeforeTheFirstTab() {
        makeBarVertical()
        let startY = cell(for: items[3]).frame.midY
        let topY = cell(for: items[0]).frame.minY + 2
        select([1, 3], showing: 0)
        startDrag(on: items[3])
        movePointerInVerticalBar(from: startY, to: topY)
        assistant.performDragOperation(nil)

        XCTAssertEqual(delegate.droppedItems?.map { $0.label }, ["Tab 1", "Tab 3"])
        XCTAssertTrue(delegate.dropAnchor === items[0], "anchor was \(delegate.dropAnchor?.label ?? "the end")")
        XCTAssertEqual(barLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 3", "Tab 4"])
    }

    func testInAVerticalBarASnapBackPutsEachTabBackWhereItWas() {
        makeBarVertical()
        delegate.allowsNewWindow = false
        let startY = cell(for: items[3]).frame.midY
        let topY = cell(for: items[0]).frame.minY + 2
        select([1, 3], showing: 0)
        startDrag(on: items[3])
        movePointerInVerticalBar(from: startY, to: topY)
        assistant.setDestinationTabBar(nil)
        assistant.draggedImageEnded(at: NSPoint(x: 300, y: 300), operation: [])

        XCTAssertEqual(barLabels, ["Tab 0", "Tab 1", "Tab 2", "Tab 3", "Tab 4"])
    }

    // The pressed tab is the last of three, so the block reaches well above
    // the pointer.
    func testInAVerticalBarABlockPressedNearItsEndCanBeDroppedAtTheTop() {
        makeBarVertical()
        let startY = cell(for: items[3]).frame.midY
        let topY = cell(for: items[0]).frame.minY + 2
        select([0, 1, 3], showing: 0)
        startDrag(on: items[3])
        XCTAssertEqual(barLabels, ["Tab 2", "Tab 4"], "precondition")
        movePointerInVerticalBar(from: startY, to: topY)
        assistant.performDragOperation(nil)

        XCTAssertEqual(delegate.droppedItems?.map { $0.label }, ["Tab 0", "Tab 1", "Tab 3"])
        XCTAssertTrue(delegate.dropAnchor === items[2], "anchor was \(delegate.dropAnchor?.label ?? "the end")")
    }

    func testInAHorizontalBarABlockPressedNearItsEndCanBeDroppedAtTheStart() {
        let startX = cell(for: items[3]).frame.midX
        let leftX = cell(for: items[0]).frame.minX + 2
        select([0, 1, 3], showing: 0)
        startDrag(on: items[3])
        XCTAssertEqual(barLabels, ["Tab 2", "Tab 4"], "precondition")
        for i in 1...20 {
            assistant.setCurrentMouseLoc(NSPoint(x: startX + (leftX - startX) * CGFloat(i) / 20, y: 12))
            assistant.calculateDragAnimation(forTabBar: control)
        }
        assistant.performDragOperation(nil)

        XCTAssertTrue(delegate.dropAnchor === items[2], "anchor was \(delegate.dropAnchor?.label ?? "the end")")
    }

    // MARK: - A sorted bar

    /// Show the tabs out of the tab view's order, under two section headings,
    /// as a vertical bar sorted by status does.
    private let sortedOrder = [4, 2, 0, 3, 1]

    private func sort(_ bar: PSMTabBarControl, _ barItems: [NSTabViewItem]) {
        bar.displayOrder = sortedOrder.map { barItems[$0] }
        let sections: [Int: String] = [4: "S1", 2: "S1", 0: "S2", 3: "S2", 1: "S2"]
        bar.setTabGroupIdentifiers(barItems.indices.map { sections[$0]! as Any }, for: barItems)
        bar.updateWithoutAnimation()
    }

    private func labels(_ bar: PSMTabBarControl) -> [String] {
        return bar.cells().compactMap { $0 as? PSMTabBarCell }.compactMap { cell -> String? in
            if cell.isTabGroupChip {
                return "[\(cell.tabGroupIdentifier ?? "?")]"
            }
            if cell.isPlaceholder {
                return nil
            }
            return (cell.representedObject as? NSTabViewItem)?.label
        }
    }

    func testDraggingATabKeepsASortedBarInItsOrder() {
        sort(control, items)
        XCTAssertEqual(labels(control), ["[S1]", "Tab 4", "Tab 2", "[S2]", "Tab 0", "Tab 3", "Tab 1"], "precondition")
        startDrag(on: items[0])
        XCTAssertTrue(assistant.isDragging(), "precondition")
        XCTAssertEqual(labels(control), ["[S1]", "Tab 4", "Tab 2", "[S2]", "Tab 3", "Tab 1"])
    }

    // A bar sorted with no grouping shows real tab groups, whose headings can
    // be dragged. Here the sections stand in for them.
    func testDraggingAGroupKeepsASortedBarInItsOrder() {
        sort(control, items)
        let shown = ["[S1]", "Tab 4", "Tab 2", "[S2]", "Tab 0", "Tab 3", "Tab 1"]
        XCTAssertEqual(labels(control), shown, "precondition")
        let cells = control.cells().compactMap { $0 as? PSMTabBarCell }
        guard let chip = cells.first(where: { $0.isTabGroupChip && $0.tabGroupIdentifier == "S1" }) else {
            XCTFail("no heading")
            return
        }
        let members = cells.filter { !$0.isTabGroupChip && $0.tabGroupIdentifier == "S1" }
        assistant.startDraggingGroup(withChip: chip,
                                     members: members,
                                     fromTabBar: control,
                                     withMouseDownEvent: event(.leftMouseDown, at: control.convert(NSPoint(x: chip.frame.midX, y: chip.frame.midY), to: nil)))
        XCTAssertTrue(assistant.isDragging(), "precondition")
        XCTAssertEqual(labels(control).filter { !$0.hasPrefix("[") }, ["Tab 0", "Tab 3", "Tab 1"],
                       "the tabs left behind stay in the order shown")

        // Released where nothing takes it, it goes back.
        assistant.draggedImageEnded(at: NSPoint(x: -5000, y: -5000), operation: [])
        XCTAssertFalse(assistant.isDragging())
        XCTAssertEqual(labels(control), shown)
    }

    func testATabDraggedOverASortedBarKeepsItInItsOrder() {
        let otherTabView = NSTabView(frame: NSRect(x: 0, y: 0, width: 1000, height: 300))
        otherTabView.tabViewType = .noTabsNoBorder
        let other = PSMTabBarControl(frame: NSRect(x: 0, y: 300, width: 1000, height: 24))
        other.tabView = otherTabView
        otherTabView.delegate = other
        let otherDelegate = RecordingTabBarDelegate()
        other.delegate = otherDelegate
        window.contentView?.addSubview(otherTabView)
        window.contentView?.addSubview(other)
        var otherItems = [NSTabViewItem]()
        for i in 0..<5 {
            let item = NSTabViewItem(identifier: "other \(i)" as NSString)
            item.label = "Other \(i)"
            item.view = NSView()
            otherTabView.addTabViewItem(item)
            otherItems.append(item)
        }
        sort(other, otherItems)
        let expected = ["[S1]", "Other 4", "Other 2", "[S2]", "Other 0", "Other 3", "Other 1"]
        XCTAssertEqual(labels(other), expected, "precondition")
        startDrag(on: items[1])
        assistant.draggingEnteredTabBar(other, at: NSPoint(x: 10, y: 10))
        XCTAssertEqual(labels(other), expected)
    }

    // A sorted bar shows its cells out of tab view order on purpose.
    func testASortedBarPassesItsSanityCheck() {
        sort(control, items)
        XCTAssertNil(control.sanityCheckFailureReason())
    }

    // A tab dropped in a sorted bar from another bar lands in that bar's tab
    // view, wherever its slot was, and the bar stays in its order with one
    // heading per section.
    func testATabDroppedInASortedBarFromAnotherBarLandsThere() {
        let otherTabView = NSTabView(frame: NSRect(x: 0, y: 0, width: 1000, height: 300))
        otherTabView.tabViewType = .noTabsNoBorder
        let other = PSMTabBarControl(frame: NSRect(x: 0, y: 300, width: 1000, height: 24))
        other.tabView = otherTabView
        otherTabView.delegate = other
        let otherDelegate = RecordingTabBarDelegate()
        other.delegate = otherDelegate
        window.contentView?.addSubview(otherTabView)
        window.contentView?.addSubview(other)
        var otherItems = [NSTabViewItem]()
        for i in 0..<5 {
            let item = NSTabViewItem(identifier: "other \(i)" as NSString)
            item.label = "Other \(i)"
            item.view = NSView()
            otherTabView.addTabViewItem(item)
            otherItems.append(item)
        }
        sort(other, otherItems)
        startDrag(on: items[1])
        assistant.draggingEnteredTabBar(other, at: NSPoint(x: 10, y: 10))
        assistant.performDragOperation(nil)

        XCTAssertFalse(assistant.isDragging())
        XCTAssertTrue(otherTabView.tabViewItems.contains { $0 === items[1] })
        XCTAssertFalse(tabView.tabViewItems.contains { $0 === items[1] })
        // Its window would list it in the order and resort; here it isn't
        // listed, so it follows the listed tabs.
        XCTAssertEqual(labels(other), ["[S1]", "Other 4", "Other 2", "[S2]", "Other 0", "Other 3", "Other 1", "Tab 1"])
        XCTAssertNil(other.sanityCheckFailureReason())
        XCTAssertNil(control.sanityCheckFailureReason())
    }
}
