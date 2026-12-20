//
//  PSMTahoeVerticalTrackTests.swift
//  ModernTests
//
//  On macOS 27 the Tahoe style puts a vertical bar's tabs in a track, as a
//  horizontal bar's are. Around the track is the window's title bar color.
//  The track hugs the tabs: it ends just below the last one, or a margin
//  above the bar's bottom when the tabs fill the bar.
//

import XCTest
@testable import iTerm2SharedARC

@available(macOS 27, *)
final class PSMTahoeVerticalTrackTests: XCTestCase {
    private var window: NSWindow!
    private var control: PSMTabBarControl!
    private var tabView: NSTabView!

    override func setUpWithError() throws {
        try super.setUpWithError()
        guard #available(macOS 27, *) else {
            throw XCTSkip("The track is new in macOS 27")
        }
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                          styleMask: [.titled],
                          backing: .buffered,
                          defer: false)
        control = PSMTabBarControl(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
        control.style = PSMTahoeTabStyle()
        control.orientation = .verticalOrientation
        // As iTermTabBarControlView does: the style keeps its own copy.
        (control.style as! PSMTahoeTabStyle).orientation = .verticalOrientation
        control.insets = NSEdgeInsets(top: 40, left: 8, bottom: 0, right: 8)
        window.contentView?.addSubview(control)
        tabView = NSTabView(frame: NSRect(x: 200, y: 0, width: 400, height: 400))
        window.contentView?.addSubview(tabView)
        control.tabView = tabView
        tabView.delegate = control
    }

    override func tearDown() {
        tabView = nil
        control = nil
        window = nil
        super.tearDown()
    }

    private var style: PSMTahoeTabStyle {
        return control.style as! PSMTahoeTabStyle
    }

    private func addTabs(_ count: Int) {
        for i in 0..<count {
            let item = NSTabViewItem(identifier: "\(i)" as NSString)
            item.label = "\(i)"
            tabView.addTabViewItem(item)
        }
    }

    // A pill ends 1pt above its cell, and the track 2pt below the pill.
    func testTheTrackEndsJustBelowTheLastTab() {
        let track = style.verticalTrackRect(in: control.bounds, tabsMaxY: 100)
        XCTAssertEqual(track, NSRect(x: 6, y: 40, width: 188, height: 100 + 1 - 40))
    }

    func testTheTrackStopsAboveTheBarsBottom() {
        let track = style.verticalTrackRect(in: control.bounds, tabsMaxY: 1000)
        XCTAssertEqual(track, NSRect(x: 6, y: 40, width: 188, height: 400 - 6 - 40))
    }

    // As when a search hides every tab.
    func testNoTabsMeansNoTrack() {
        XCTAssertNil(style.verticalTrackRect(in: control.bounds, tabsMaxY: nil))
    }

    // A pill is its cell less some height, so the cells' sides are the pills'.
    func testTabsAreInsideTheTrack() {
        addTabs(3)
        control.updateWithoutAnimation()
        let cells = control.cells() as? [PSMTabBarCell] ?? []
        XCTAssertEqual(cells.count, 3)
        for cell in cells {
            XCTAssertEqual(cell.frame.minX, 6 + 2)
            XCTAssertEqual(cell.frame.maxX, 200 - 6 - 2)
        }
    }

    // Tabs neither fill nor scroll into the margin below the track.
    func testTabsStayClearOfTheBottomMargin() {
        XCTAssertEqual(control.scrollViewportLength, 400 - 6)
        control.style = PSMYosemiteTabStyle()
        XCTAssertEqual(control.scrollViewportLength, 400)
    }

    // Around the track is the window's title bar color, as in the toolbelt.
    func testTheBarAroundTheTrackIsTheWindowsColor() {
        XCTAssertEqual(style.verticalBarBackgroundColor, NSColor.windowBackgroundColor)
        XCTAssertEqual(PSMTahoeDarkTabStyle().verticalBarBackgroundColor, NSColor.windowBackgroundColor)
    }
}
