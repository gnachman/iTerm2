//
//  PSMTabTitleRedrawTests.swift
//  ModernTests
//
//  Programs that retitle their tab every second often send the same title
//  again. Setting a label that didn't change must not redraw anything.
//

import XCTest
@testable import iTerm2SharedARC

// Records what the bar was asked to redraw.
private final class TitleRecordingTabBar: PSMTabBarControl {
    var invalidatedRects = [NSRect]()
    var invalidatedAll = false

    override var needsDisplay: Bool {
        didSet {
            if needsDisplay {
                invalidatedAll = true
            }
        }
    }

    override func setNeedsDisplay(_ invalidRect: NSRect) {
        invalidatedRects.append(invalidRect)
        super.setNeedsDisplay(invalidRect)
    }

    func resetRecording() {
        invalidatedRects.removeAll()
        invalidatedAll = false
    }
}

final class PSMTabTitleRedrawTests: XCTestCase {
    private var window: NSWindow!
    private var control: TitleRecordingTabBar!
    private var tabView: NSTabView!
    private var cell: PSMTabBarCell!

    override func setUp() {
        super.setUp()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.titled],
                          backing: .buffered,
                          defer: false)
        control = TitleRecordingTabBar(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
        control.style.tabBar = control
        control.orientation = .verticalOrientation
        window.contentView?.addSubview(control)
        tabView = NSTabView(frame: NSRect(x: 200, y: 0, width: 400, height: 400))
        window.contentView?.addSubview(tabView)
        control.tabView = tabView
        tabView.delegate = control
        for label in ["one", "agent\nwork 1m", "three"] {
            let item = NSTabViewItem(identifier: label as NSString)
            item.label = label
            tabView.addTabViewItem(item)
        }
        control.updateWithoutAnimation()
        cell = (control.cells() as? [PSMTabBarCell])?[1]
        finishTitleUpdate()
        control.resetRecording()
    }

    override func tearDown() {
        cell = nil
        tabView = nil
        control = nil
        window = nil
        super.tearDown()
    }

    // The cell applies a new title's size and redraws after a short timer. Run that step now
    // instead of waiting for the timer, so the tests don't depend on timing.
    private func finishTitleUpdate() {
        cell.perform(NSSelectorFromString("updateStringValue:"), with: nil)
    }

    func testSameLabelAgainDoesNothing() {
        XCTAssertEqual(cell.stringValue, "agent")
        XCTAssertEqual(cell.subtitleString, "work 1m")

        cell.stringValue = "agent\nwork 1m"

        // Setting a cell's value redraws it synchronously (NSCell calls the control's
        // -updateCellInside:), so nothing recorded here means nothing was set.
        XCTAssertEqual(control.invalidatedRects, [])
        XCTAssertFalse(control.invalidatedAll)
        // Setting a value also schedules a timer that remeasures the title and can
        // lay out the whole bar. That is the costly part, so it must not start either.
        XCTAssertNil(cell.value(forKey: "delayedStringValueTimer"),
                     "an unchanged label must not schedule a remeasure")
        XCTAssertEqual(cell.stringValue, "agent")
        XCTAssertEqual(cell.subtitleString, "work 1m")
    }

    func testChangedSubtitleIsStillApplied() {
        let dirtyFrame = control.style.dirtyFrame(for: cell)

        cell.stringValue = "agent\nwork 2m"
        finishTitleUpdate()

        XCTAssertEqual(cell.stringValue, "agent")
        XCTAssertEqual(cell.subtitleString, "work 2m")
        XCTAssertFalse(control.invalidatedAll)
        XCTAssertFalse(control.invalidatedRects.isEmpty, "a real change redraws its tab")
        for rect in control.invalidatedRects {
            XCTAssertEqual(rect, dirtyFrame, "only its tab")
        }
    }

    /// A new cell's -stringValue is already "", so comparing with it would skip a first
    /// empty label and leave the cell never set.
    func testFirstEmptyLabelOfANewCellIsApplied() {
        let newCell = PSMTabBarCell(controlView: control)!
        XCTAssertNil(newCell.objectValue, "test setup: a new cell has no value")

        newCell.stringValue = ""

        XCTAssertEqual(newCell.objectValue as? String, "")
    }

    func testRemovingTheSubtitleIsAChange() {
        cell.stringValue = "agent"
        finishTitleUpdate()

        XCTAssertEqual(cell.stringValue, "agent")
        XCTAssertNil(cell.subtitleString)
        XCTAssertTrue(!control.invalidatedRects.isEmpty || control.invalidatedAll,
                      "removing the subtitle redraws the tab")
    }
}
