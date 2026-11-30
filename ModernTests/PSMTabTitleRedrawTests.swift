//
//  PSMTabTitleRedrawTests.swift
//  ModernTests
//
//  Programs that retitle their tab every second made the tab bar relayout
//  and repaint the whole bar for each one. A label that didn't change must
//  cost nothing, and a changed title must redraw only its own tab unless its
//  new length can move the other tabs.
//

import XCTest
@testable import iTerm2SharedARC

// Records what the bar was asked to redraw. A view outside a window doesn't
// keep needsDisplay, so asserting on it would pass without testing anything.
private final class RecordingTabBar: PSMTabBarControl {
    var invalidatedRects = [NSRect]()
    override func setNeedsDisplay(_ invalidRect: NSRect) {
        invalidatedRects.append(invalidRect)
        super.setNeedsDisplay(invalidRect)
    }
}

final class PSMTabTitleRedrawTests: XCTestCase {
    private var control: RecordingTabBar!
    private var cell: PSMTabBarCell!

    override func setUp() {
        super.setUp()
        control = RecordingTabBar(frame: NSRect(x: 0, y: 0, width: 900, height: 24))
        control.style.tabBar = control
        control.sizeCellsToFit = false
        cell = PSMTabBarCell(controlView: control)!
        cell.frame = NSRect(x: 100, y: 0, width: 150, height: 24)
        control.cells().add(cell)
        cell.stringValue = "agent\nwork 1m"
        settle()
        control.invalidatedRects = []
    }

    override func tearDown() {
        cell = nil
        control = nil
        super.tearDown()
    }

    // Lets the cell's delayed title timer and any scheduled relayout run, then
    // draws so that nothing is pending.
    private func settle() {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        control.displayIfNeeded()
    }

    func testSameLabelAgainDoesNothing() {
        cell.stringValue = "agent\nwork 1m"
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        XCTAssertEqual(control.invalidatedRects, [])
        XCTAssertFalse(control.needsUpdate)
        XCTAssertEqual(cell.stringValue, "agent")
        XCTAssertEqual(cell.subtitleString, "work 1m")
    }

    func testChangedSubtitleIsStillApplied() {
        cell.stringValue = "agent\nwork 2m"
        XCTAssertEqual(cell.stringValue, "agent")
        XCTAssertEqual(cell.subtitleString, "work 2m")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.25))
        XCTAssertEqual(control.invalidatedRects, [control.style.dirtyFrame(for: cell)],
                       "a real change redraws its tab")
    }

    func testRemovingTheSubtitleIsAChange() {
        cell.stringValue = "agent"
        XCTAssertEqual(cell.stringValue, "agent")
        XCTAssertNil(cell.subtitleString)
    }

    func testEvenTabsRedrawOnlyTheChangedTab() {
        control.titleDidChange(for: cell)
        XCTAssertFalse(control.needsUpdate, "tab widths don't depend on titles")
        XCTAssertEqual(control.invalidatedRects, [control.style.dirtyFrame(for: cell)],
                       "only the changed tab")
    }

    func testUnevenTabsRelayoutOnce() {
        control.sizeCellsToFit = true
        settle()
        let other = PSMTabBarCell(controlView: control)!
        control.cells().add(other)
        control.titleDidChange(for: cell)
        control.titleDidChange(for: other)
        XCTAssertTrue(control.needsUpdate, "widths follow titles, so lay out")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertFalse(control.needsUpdate, "one relayout served both")
    }

    func testTabInOverflowMenuRelayouts() {
        cell.isInOverflowMenu = true
        control.titleDidChange(for: cell)
        XCTAssertTrue(control.needsUpdate, "the overflow menu shows titles")
    }
}
