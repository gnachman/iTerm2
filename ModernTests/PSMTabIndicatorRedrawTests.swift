//
//  PSMTabIndicatorRedrawTests.swift
//  ModernTests
//
//  A tab makes room for its activity indicator when it draws. In a vertical
//  bar showing or hiding the indicator doesn't change the tab's size, so
//  nothing else redraws it: the tab must redraw itself or its shortcut stays
//  where the indicator left it.
//

import XCTest
@testable import iTerm2SharedARC

// Records what the bar was asked to redraw.
private final class IndicatorRecordingTabBar: PSMTabBarControl {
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

    func redrew(_ cell: PSMTabBarCell) -> Bool {
        return invalidatedAll || invalidatedRects.contains { $0.contains(cell.frame) }
    }
}

// Shows a progress bar of its own for a tab with visible progress, as iTerm2's tab bar does, in place
// of the tab's indicator.
private final class CustomProgressBarTabBar: PSMTabBarControl {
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

    override func shouldShowCustomProgressBar(forTabCell cell: PSMTabBarCell) -> Bool {
        return cell.progress.rawValue >= PSMProgress.successBase.rawValue
    }

    override func customProgressBarView(forTabCell cell: PSMTabBarCell) -> NSView? {
        return NSView()
    }

    func resetRecording() {
        invalidatedRects.removeAll()
        invalidatedAll = false
    }
}

final class PSMTabIndicatorRedrawTests: XCTestCase {
    private var window: NSWindow!
    private var control: IndicatorRecordingTabBar!
    private var tabView: NSTabView!
    private var cell: PSMTabBarCell!

    override func setUp() {
        super.setUp()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.titled],
                          backing: .buffered,
                          defer: false)
        control = IndicatorRecordingTabBar(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
        control.style.tabBar = control
        control.orientation = .verticalOrientation
        window.contentView?.addSubview(control)
        tabView = NSTabView(frame: NSRect(x: 200, y: 0, width: 400, height: 400))
        window.contentView?.addSubview(tabView)
        control.tabView = tabView
        tabView.delegate = control
        for label in ["one", "two", "three"] {
            let item = NSTabViewItem(identifier: label as NSString)
            item.label = label
            tabView.addTabViewItem(item)
        }
        control.updateWithoutAnimation()
        // A background tab, so its progress isn't treated as stopped.
        cell = (control.cells() as? [PSMTabBarCell])?[1]
        XCTAssertNotEqual(cell.state, .on)
        control.resetRecording()
    }

    override func tearDown() {
        cell = nil
        tabView = nil
        control = nil
        window = nil
        super.tearDown()
    }

    func testStartingToProcessRedrawsTheTab() {
        cell.isProcessing = true

        XCTAssertEqual(cell.indicator?.isHidden, false)
        XCTAssertTrue(control.redrew(cell))
    }

    func testFinishingProcessingRedrawsTheTab() {
        cell.isProcessing = true
        control.resetRecording()

        cell.isProcessing = false

        XCTAssertEqual(cell.indicator?.isHidden, true)
        XCTAssertTrue(control.redrew(cell))
    }

    func testEndingProgressRedrawsTheTab() {
        cell.progress = PSMProgress(rawValue: PSMProgress.successBase.rawValue + 50)!
        control.resetRecording()

        cell.progress = .stopped

        XCTAssertEqual(cell.indicator?.isHidden, true)
        XCTAssertTrue(control.redrew(cell))
    }

    func testAProgressChangeThatKeepsTheIndicatorDoesNotRedrawTheTab() {
        cell.progress = PSMProgress(rawValue: PSMProgress.successBase.rawValue + 50)!
        control.resetRecording()

        cell.progress = PSMProgress(rawValue: PSMProgress.successBase.rawValue + 60)!

        XCTAssertFalse(control.redrew(cell))
    }

    // A tab with a progress bar of the bar's own hides its indicator, so a progress tick changes
    // nothing in the tab and must not lay out or redraw the bar.
    func testAProgressTickUnderACustomProgressBarDoesNotRedrawTheBar() {
        let control = CustomProgressBarTabBar(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
        control.style.tabBar = control
        control.orientation = .verticalOrientation
        window.contentView?.addSubview(control)
        let tabView = NSTabView(frame: NSRect(x: 200, y: 0, width: 400, height: 400))
        window.contentView?.addSubview(tabView)
        control.tabView = tabView
        tabView.delegate = control
        for label in ["one", "two"] {
            let item = NSTabViewItem(identifier: label as NSString)
            item.label = label
            tabView.addTabViewItem(item)
        }
        control.updateWithoutAnimation()
        let identifier = "two" as NSString
        control.setProgress(PSMProgress(rawValue: PSMProgress.successBase.rawValue + 50)!,
                            forTabWithIdentifier: identifier)
        let cell = (control.cells() as? [PSMTabBarCell])?[1]
        XCTAssertEqual(cell?.indicator?.isHidden, true)
        control.resetRecording()

        control.setProgress(PSMProgress(rawValue: PSMProgress.successBase.rawValue + 51)!,
                            forTabWithIdentifier: identifier)

        XCTAssertEqual(cell?.indicator?.isHidden, true)
        XCTAssertEqual(control.invalidatedRects, [])
        XCTAssertFalse(control.invalidatedAll)
    }
}
