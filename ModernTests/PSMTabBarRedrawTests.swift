//
//  PSMTabBarRedrawTests.swift
//  ModernTests
//
//  A change that shows only in one tab must not lay out and redraw the whole tab bar, because
//  programs that animate their titles make it frequent.
//

import XCTest
@testable import iTerm2SharedARC

final class PSMTabBarRedrawTests: XCTestCase {
    private var savedTabPosition = Int32(0)
    private var fixture: TerminalWindowTestFixture!

    override func setUp() {
        super.setUp()
        savedTabPosition = iTermPreferences.int(forKey: kPreferenceKeyTabPosition)
        iTermPreferences.setInt(2 /* PSMTab_LeftTab */, forKey: kPreferenceKeyTabPosition)
        fixture = TerminalWindowTestFixture()
        _ = fixture.addTab()
        _ = fixture.addTab()
    }

    override func tearDown() {
        fixture.close()
        fixture = nil
        iTermPreferences.setInt(savedTabPosition, forKey: kPreferenceKeyTabPosition)
        super.tearDown()
    }

    private func findTabBar(in view: NSView) -> PSMTabBarControl? {
        if let bar = view as? PSMTabBarControl {
            return bar
        }
        return view.subviews.lazy.compactMap { self.findTabBar(in: $0) }.first
    }

    private func tabBar() throws -> PSMTabBarControl {
        let frameView = try XCTUnwrap(fixture.window.contentView?.superview)
        let bar = try XCTUnwrap(findTabBar(in: frameView))
        fixture.window.layoutIfNeeded()
        return bar
    }

    // PSMTabBarControl's conformance is private.
    private func layoutDependsOnContents(of cell: PSMTabBarCell, in bar: PSMTabBarControl) throws -> Bool {
        return try XCTUnwrap(bar as Any as? PSMTabBarControlProtocol).layoutDepends(onContentsOf: cell)
    }

    func testContentsOfAVisibleTabDoNotAffectLayoutOfAVerticalBar() throws {
        let bar = try tabBar()
        let cells = try XCTUnwrap(bar.cells() as? [PSMTabBarCell])
        XCTAssertEqual(cells.count, 3)
        for cell in cells {
            XCTAssertFalse(try layoutDependsOnContents(of: cell, in: bar))
        }
    }

    func testRenameCanChangeSmartTruncationForOtherTabs() throws {
        let bar = try tabBar()
        let cells = try XCTUnwrap(bar.cells() as? [PSMTabBarCell])
        bar.smartTruncation = true
        cells[0].stringValue = "alpha first"
        cells[1].stringValue = "bravo other"
        cells[2].stringValue = "delta third"
        bar.updateWithoutAnimation()
        XCTAssertEqual(cells[0].truncationStyle, .byTruncatingTail)

        cells[1].stringValue = "alpha other"
        XCTAssertTrue(try layoutDependsOnContents(of: cells[1], in: bar))
        bar.updateWithoutAnimation()
        XCTAssertEqual(cells[0].truncationStyle, .byTruncatingHead)
        XCTAssertFalse(try layoutDependsOnContents(of: cells[1], in: bar))
    }

    func testVisibleSpinnerNeedsLayoutWhenMissingOrMisplaced() throws {
        let bar = try tabBar()
        let cell = try XCTUnwrap((bar.cells() as? [PSMTabBarCell])?.last)
        let indicator = try XCTUnwrap(cell.indicator)
        indicator.removeFromSuperview()
        indicator.isHidden = true
        XCTAssertFalse(try layoutDependsOnContents(of: cell, in: bar))

        indicator.isHidden = false
        XCTAssertTrue(try layoutDependsOnContents(of: cell, in: bar))

        indicator.frame = cell.indicatorRect(forFrame: cell.frame)
        bar.addSubview(indicator)
        XCTAssertFalse(try layoutDependsOnContents(of: cell, in: bar))

        indicator.isHidden = true
        cell.frame = cell.frame.offsetBy(dx: 0, dy: -cell.frame.height)
        XCTAssertFalse(try layoutDependsOnContents(of: cell, in: bar))

        indicator.isHidden = false
        XCTAssertTrue(try layoutDependsOnContents(of: cell, in: bar))
    }

    func testContentsOfATabShownElsewhereAffectLayout() throws {
        let bar = try tabBar()
        let cell = try XCTUnwrap((bar.cells() as? [PSMTabBarCell])?.last)

        cell.isInOverflowMenu = true
        XCTAssertTrue(try layoutDependsOnContents(of: cell, in: bar))
        cell.isInOverflowMenu = false

        cell.frame = .zero
        XCTAssertTrue(try layoutDependsOnContents(of: cell, in: bar))
    }

    // A collapsed group's chip may show a hidden tab's title, but its size doesn't depend on it.
    func testContentsOfACollapsedTabDoNotAffectLayout() throws {
        let bar = try tabBar()
        let cell = try XCTUnwrap((bar.cells() as? [PSMTabBarCell])?.last)
        cell.isCollapsedHidden = true
        cell.frame = .zero
        XCTAssertFalse(try layoutDependsOnContents(of: cell, in: bar))
    }

    // Smart truncation counts every tab, hidden ones included, so renaming a collapsed tab can change
    // which end the visible tabs truncate.
    func testRenamingACollapsedTabCanChangeSmartTruncation() throws {
        let bar = try tabBar()
        let cells = try XCTUnwrap(bar.cells() as? [PSMTabBarCell])
        bar.smartTruncation = true
        cells[0].stringValue = "alpha-shell"
        cells[1].stringValue = "alpha-other"
        cells[2].stringValue = "alpha-third"
        bar.updateWithoutAnimation()
        XCTAssertEqual(cells[0].truncationStyle, .byTruncatingHead)

        cells[2].isCollapsedHidden = true
        cells[2].frame = .zero
        cells[2].stringValue = "delta-shell"
        XCTAssertTrue(try layoutDependsOnContents(of: cells[2], in: bar))

        // A change that keeps what's counted still skips layout.
        cells[2].stringValue = "⠂ delta-shell"
        XCTAssertFalse(try layoutDependsOnContents(of: cells[2], in: bar))
    }

    // An animated title usually changes without changing what smart truncation counts, so it
    // shouldn't recount every tab.
    func testTitleChangeThatKeepsSmartTruncationKeyDoesNotRecount() throws {
        let bar = try tabBar()
        let cells = try XCTUnwrap(bar.cells() as? [PSMTabBarCell])
        bar.smartTruncation = true
        cells[0].stringValue = "alpha first"
        cells[1].stringValue = "⠐ bravo other"
        cells[2].stringValue = "delta third"
        bar.updateWithoutAnimation()
        let otherKey = try XCTUnwrap(cells[0].smartTruncationKey as NSArray?)

        // Only the spinner glyph changes, which the prefix skips.
        cells[1].stringValue = "⠂ bravo other"
        XCTAssertFalse(try layoutDependsOnContents(of: cells[1], in: bar))
        XCTAssertTrue(cells[0].smartTruncationKey as NSArray? === otherKey)

        // A change to what's counted recounts, and remembers what it counted.
        cells[1].stringValue = "bravo changed"
        XCTAssertFalse(try layoutDependsOnContents(of: cells[1], in: bar))
        XCTAssertFalse(cells[0].smartTruncationKey as NSArray? === otherKey)
        XCTAssertEqual(cells[1].smartTruncationKey as NSArray?, ["bravo", "anged", NSNull()] as NSArray)
    }
}

// Records what a tab bar is asked to redraw.
private final class RedrawRecordingTabBar: PSMTabBarControl {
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
}

// NSCell tells its control to redraw when its value changes, and NSControl redraws all of itself.
// A tab bar should redraw only the tab that changed.
final class PSMTabBarCellRedrawTests: XCTestCase {
    private var window: NSWindow!
    private var control: RedrawRecordingTabBar!
    private var tabView: NSTabView!

    override func setUp() {
        super.setUp()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.titled],
                          backing: .buffered,
                          defer: false)
        control = RedrawRecordingTabBar(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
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
    }

    override func tearDown() {
        tabView = nil
        control = nil
        window = nil
        super.tearDown()
    }

    private var cells: [PSMTabBarCell] {
        return control.cells() as? [PSMTabBarCell] ?? []
    }

    func testSettingTitleRedrawsOnlyThatTab() throws {
        let cell = cells[1]
        XCTAssertFalse(cell.frame.isEmpty)
        let dirtyFrame = control.style.dirtyFrame(for: cell)
        control.invalidatedRects.removeAll()
        control.invalidatedAll = false

        cell.stringValue = "renamed"

        XCTAssertFalse(control.invalidatedAll)
        XCTAssertEqual(cell.stringValue, "renamed")
        XCTAssertFalse(control.invalidatedRects.isEmpty)
        for rect in control.invalidatedRects {
            XCTAssertEqual(rect, dirtyFrame)
        }
        // NSCell still has its control: nothing hides it during the change.
        XCTAssertTrue(cell.controlView === control)
    }

    func testSettingTitleOfACollapsedTabRedrawsTheWholeBar() throws {
        let cell = cells[1]
        cell.isCollapsedHidden = true
        cell.frame = .zero
        control.invalidatedRects.removeAll()
        control.invalidatedAll = false

        cell.stringValue = "renamed"

        XCTAssertTrue(control.invalidatedAll || control.invalidatedRects.contains(control.bounds))
    }
}
