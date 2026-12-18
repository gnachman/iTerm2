//
//  PSMTabDragSourceBarLockTests.swift
//  iTerm2XCTests
//
//  A tab drag stays locked to its source tab bar until the pointer moves well
//  away from the bar. While locked it can only reorder: leaving the bar is
//  deferred, and a release anywhere drops the tab back into the bar instead of
//  tearing it off into a new window.
//

import XCTest
@testable import iTerm2SharedARC

final class PSMTabDragSourceBarLockTests: XCTestCase {
    private var window: NSWindow!
    private var tabView: NSTabView!
    private var control: PSMTabBarControl!
    private var dragDriver: FakeTabDragSessionDriver!
    private var savedDragDriver: PSMTabDragSessionDriver!

    // Where a horizontal bar's drag starts on screen along Y. macOS may move the
    // window, so this is only a reference: a horizontal bar's lock looks at how
    // far Y moves from it, never at where the bar is.
    private let startY: CGFloat = 388

    /// Screen X for `x` in the window, which macOS may have moved.
    private func screenX(_ x: CGFloat) -> CGFloat {
        return window.frame.minX + x
    }

    private var assistant: PSMTabDragAssistant {
        return PSMTabDragAssistant.shared()
    }

    override func setUp() {
        super.setUp()
        // Never arm a real NSDraggingSession; see FakeTabDragSessionDriver.
        savedDragDriver = assistant.dragSessionDriver
        dragDriver = FakeTabDragSessionDriver()
        assistant.dragSessionDriver = dragDriver
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.titled],
                          backing: .buffered,
                          defer: false)
        window.contentView?.wantsLayer = true
    }

    override func tearDown() {
        assistant.finishDrag()
        assistant.dragSessionDriver = savedDragDriver
        savedDragDriver = nil
        dragDriver = nil
        control = nil
        tabView = nil
        window = nil
        super.tearDown()
    }

    private func makeBar(tabCount: Int) {
        tabView = NSTabView(frame: NSRect(x: 0, y: 0, width: 600, height: 376))
        tabView.tabViewType = .noTabsNoBorder
        control = PSMTabBarControl(frame: NSRect(x: 0, y: 376, width: 600, height: 24))
        // No delegate: the bar messages several "optional" delegate methods without
        // checking for them, and nothing here needs one. Without a delegate a drop
        // that isn't into the bar can only snap back, so a tab that lands in a new
        // slot proves the drop went into the bar.
        control.tabView = tabView
        tabView.delegate = control
        window.contentView?.addSubview(tabView)
        window.contentView?.addSubview(control)
        for i in 0..<tabCount {
            let item = NSTabViewItem(identifier: "tab \(i)" as NSString)
            item.label = "Tab \(i)"
            item.view = NSView()
            tabView.addTabViewItem(item)
        }
        control.updateWithoutAnimation()
    }

    /// Put the bar down the left side of the window.
    private func makeBarVertical() {
        control.frame = NSRect(x: 0, y: 0, width: 150, height: 400)
        tabView.frame = NSRect(x: 150, y: 0, width: 450, height: 400)
        control.orientation = .verticalOrientation
        // The style keeps its own copy of the orientation, which the app's bar
        // subclass sets (iTermTabBarControlView).
        control.style.orientation = .verticalOrientation
        control.updateWithoutAnimation()
    }

    /// Starts dragging the first tab and returns where the drag began. A
    /// horizontal bar's drag begins at `startY`; a vertical bar's begins at the
    /// tab's middle, in screen coordinates.
    @discardableResult
    private func startDraggingFirstTab() -> NSPoint {
        let cell = control.cells().compactMap { $0 as? PSMTabBarCell }.first { !$0.isPlaceholder }!
        let vertical = (control.orientation == .verticalOrientation)
        let pointInBar = vertical ? NSPoint(x: 75, y: cell.frame.midY) : NSPoint(x: cell.frame.midX, y: 12)
        let event = NSEvent.mouseEvent(with: .leftMouseDown,
                                       location: control.convert(pointInBar, to: nil),
                                       modifierFlags: [],
                                       timestamp: 0,
                                       windowNumber: window.windowNumber,
                                       context: nil,
                                       eventNumber: 0,
                                       clickCount: 1,
                                       pressure: 1)!
        assistant.startDragging(cell, fromTabBar: control, withMouseDownEvent: event)
        // AppKit's drag-began callback arms the threshold.
        let start = vertical ? window.convertPoint(toScreen: control.convert(pointInBar, to: nil))
                             : NSPoint(x: screenX(cell.frame.midX), y: startY)
        dragDriver.currentMouseLocation = start
        assistant.draggingBegan(at: start)
        return start
    }

    func testDragStaysLockedUntilPointerIsFarFromTheBar() {
        makeBar(tabCount: 3)
        startDraggingFirstTab()

        dragDriver.simulateMouseMove(to: NSPoint(x: screenX(200), y: startY + 30))
        XCTAssertTrue(assistant.dragIsLockedToSourceTabBar,
                      "a 30pt vertical wobble is still a reorder")

        dragDriver.simulateMouseMove(to: NSPoint(x: screenX(200), y: startY + 45))
        XCTAssertFalse(assistant.dragIsLockedToSourceTabBar)

        dragDriver.simulateMouseMove(to: NSPoint(x: screenX(200), y: startY))
        XCTAssertFalse(assistant.dragIsLockedToSourceTabBar,
                       "once unlocked, coming back does not relock")
    }

    func testLeavingTheSourceBarWhileLockedIsDeferred() {
        makeBar(tabCount: 3)
        startDraggingFirstTab()

        dragDriver.simulateMouseMove(to: NSPoint(x: screenX(200), y: startY - 30))
        control.draggingExited(nil)
        XCTAssertTrue(assistant.destinationTabBar() === control,
                      "the drop target left while the drag was still locked to the bar")

        dragDriver.simulateMouseMove(to: NSPoint(x: screenX(200), y: startY - 45))
        XCTAssertNil(assistant.destinationTabBar(),
                     "the deferred exit was not replayed once the drag unlocked")
    }

    func testReleasingOffTheBarWhileLockedReordersInsteadOfTearingOff() {
        makeBar(tabCount: 3)
        let dragged = tabView.tabViewItem(at: 0)
        startDraggingFirstTab()

        // Drag toward the end of the bar, drifting below it.
        dragDriver.simulateMouseMove(to: NSPoint(x: screenX(590), y: startY - 30))
        control.draggingExited(nil)
        dragDriver.simulateMouseMove(to: NSPoint(x: screenX(595), y: startY - 30))
        assistant.calculateDragAnimation(forTabBar: control)

        // Nothing accepted the drop, so AppKit reports a failed drag.
        assistant.draggedImageEnded(at: NSPoint(x: screenX(595), y: startY - 30), operation: [])

        XCTAssertFalse(assistant.isDragging())
        XCTAssertEqual(tabView.numberOfTabViewItems, 3)
        XCTAssertEqual(tabView.indexOfTabViewItem(dragged), 2,
                       "the tab should have been dropped into the slot it was tracking")
    }

    func testDraggingAlongTheBarWellOutOfTheWindowUnlocks() {
        makeBar(tabCount: 3)
        startDraggingFirstTab()

        // Straight along the bar, past its right end, which is the window's edge.
        dragDriver.simulateMouseMove(to: NSPoint(x: window.frame.maxX + 30, y: startY))
        XCTAssertTrue(assistant.dragIsLockedToSourceTabBar,
                      "a small overshoot past the window is still a reorder")

        dragDriver.simulateMouseMove(to: NSPoint(x: window.frame.maxX + 45, y: startY))
        XCTAssertFalse(assistant.dragIsLockedToSourceTabBar,
                       "the bar does not go on past its window")
    }

    func testReleasingJustPastTheEndOfTheWindowReorders() {
        makeBar(tabCount: 3)
        let dragged = tabView.tabViewItem(at: 0)
        startDraggingFirstTab()

        // Along the bar to its end, then a little past the window's edge.
        dragDriver.simulateMouseMove(to: NSPoint(x: window.frame.maxX - 10, y: startY))
        control.draggingExited(nil)
        let release = NSPoint(x: window.frame.maxX + 10, y: startY)
        dragDriver.simulateMouseMove(to: release)
        assistant.calculateDragAnimation(forTabBar: control)
        assistant.draggedImageEnded(at: release, operation: [])

        XCTAssertEqual(tabView.indexOfTabViewItem(dragged), 2,
                       "overshooting the end of the bar a little must not tear the tab off")
    }

    func testDraggingOffTheTopOfAVerticalBarAndWellOutOfTheWindowUnlocks() {
        makeBar(tabCount: 3)
        makeBarVertical()
        let start = startDraggingFirstTab()

        // Straight up, over the title bar, toward a window above this one.
        dragDriver.simulateMouseMove(to: NSPoint(x: start.x, y: window.frame.maxY + 30))
        XCTAssertTrue(assistant.dragIsLockedToSourceTabBar,
                      "a small overshoot past the window is still a reorder")

        dragDriver.simulateMouseMove(to: NSPoint(x: start.x, y: window.frame.maxY + 45))
        XCTAssertFalse(assistant.dragIsLockedToSourceTabBar,
                       "a tab dragged straight out of the window must be free to leave")
    }

    func testLeavingTheTopOfAVerticalBarIsReplayedOnceOutOfTheWindow() {
        makeBar(tabCount: 3)
        makeBarVertical()
        let start = startDraggingFirstTab()

        // Over the title bar: off the bar, but still in the window.
        dragDriver.simulateMouseMove(to: NSPoint(x: start.x, y: window.frame.maxY - 5))
        control.draggingExited(nil)
        XCTAssertTrue(assistant.destinationTabBar() === control,
                      "the drop target left while the drag was still locked to the bar")

        dragDriver.simulateMouseMove(to: NSPoint(x: start.x, y: window.frame.maxY + 45))
        XCTAssertNil(assistant.destinationTabBar(),
                     "the deferred exit was not replayed once the drag left the window")
    }

    func testSingleTabDragIsNeverLocked() {
        makeBar(tabCount: 1)
        startDraggingFirstTab()

        dragDriver.simulateMouseMove(to: NSPoint(x: screenX(200), y: startY + 5))
        XCTAssertFalse(assistant.dragIsLockedToSourceTabBar,
                       "a lone tab has nothing to reorder, so it must be free to leave")
    }
}
