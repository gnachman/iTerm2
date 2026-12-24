//
//  PSMTabBarTopAccessoryTests.swift
//  ModernTests
//
//  A vertical tab bar can show a view, such as a search field, in a band at
//  its top. The window reserves the band by adding it to the bar's top inset,
//  and the bar centers the view in it.
//

import XCTest
@testable import iTerm2SharedARC

final class PSMTabBarTopAccessoryTests: XCTestCase {
    private var control: PSMTabBarControl!
    private var accessory: NSView!

    override func setUp() {
        super.setUp()
        control = PSMTabBarControl(frame: NSRect(x: 0, y: 0, width: 200, height: 400))
        // A style that leaves the view where the bar puts it by default.
        control.style = PSMYosemiteTabStyle()
        control.orientation = .verticalOrientation
        accessory = NSView(frame: NSRect(x: 0, y: 0, width: 50, height: 22))
    }

    override func tearDown() {
        control = nil
        accessory = nil
        super.tearDown()
    }

    func testCenteredInTheBandBelowTheRestOfTheInset() {
        control.insets = NSEdgeInsets(top: 40, left: 4, bottom: 0, right: 6)
        control.topAccessoryBandHeight = 30
        control.topAccessoryView = accessory
        XCTAssertTrue(accessory.superview === control)
        XCTAssertFalse(accessory.isHidden)
        // The band is the last 30 points of the 40 point inset.
        XCTAssertEqual(accessory.frame, NSRect(x: 4 + 8, y: 10 + 4, width: 200 - 4 - 6 - 16, height: 22))
    }

    func testFollowsInsetAndWidthChanges() {
        control.topAccessoryBandHeight = 30
        control.topAccessoryView = accessory
        control.insets = NSEdgeInsets(top: 50, left: 0, bottom: 0, right: 0)
        XCTAssertEqual(accessory.frame.minY, 24)
        control.frame = NSRect(x: 0, y: 0, width: 300, height: 400)
        XCTAssertEqual(accessory.frame.width, 300 - 16)
    }

    // On macOS 27 the Tahoe style puts a vertical bar's tabs in a track and
    // lines the view up with the track's sides, whatever the insets.
    func testLinesUpWithTheTahoeTrack() throws {
        guard #available(macOS 27, *) else {
            throw XCTSkip("The track is new in macOS 27")
        }
        control.style = PSMTahoeTabStyle()
        control.insets = NSEdgeInsets(top: 40, left: 8, bottom: 0, right: 8)
        control.topAccessoryBandHeight = 30
        control.topAccessoryView = accessory
        XCTAssertEqual(accessory.frame.minX, 6)
        XCTAssertEqual(accessory.frame.width, 200 - 12)
    }

    func testTahoeOverrideRelayoutsAnOpenVerticalBar() throws {
        guard #available(macOS 27, *) else {
            throw XCTSkip("The track is new in macOS 27")
        }
        pinAdvancedSetting("UseTahoeStyleTabs", to: false)
        let bar = iTermTabBarControlView(frame: control.frame)
        bar.style = PSMTahoeTabStyle()
        bar.orientation = .verticalOrientation
        bar.insets = NSEdgeInsets(top: 40, left: 8, bottom: 0, right: 8)
        bar.topAccessoryBandHeight = 30
        bar.topAccessoryView = accessory
        XCTAssertEqual(accessory.frame.minX, 6)
        withAdvancedSetting("UseTahoeStyleTabs", true) {
            NotificationCenter.default.post(name: Notification.Name(iTermAdvancedSettingsDidChange), object: nil)
            XCTAssertEqual(accessory.frame.minX, 16)
            XCTAssertEqual(bar.scrollViewportLength, 400)
        }
        NotificationCenter.default.post(name: Notification.Name(iTermAdvancedSettingsDidChange), object: nil)
        XCTAssertEqual(accessory.frame.minX, 6)
        XCTAssertEqual(bar.scrollViewportLength, 394)
    }

    // It is what the view looks like it spans, its alignment rect, that
    // lines up with the track.
    func testTheAlignmentRectLinesUpWithTheTahoeTrack() throws {
        guard #available(macOS 27, *) else {
            throw XCTSkip("The track is new in macOS 27")
        }
        let inset = InsetView(frame: NSRect(x: 0, y: 0, width: 50, height: 22))
        inset.insets = NSEdgeInsets(top: 0, left: -1, bottom: 0, right: 4)
        control.style = PSMTahoeTabStyle()
        control.topAccessoryBandHeight = 30
        control.topAccessoryView = inset
        XCTAssertEqual(inset.frame.minX, 6 + 1)
        XCTAssertEqual(inset.frame.maxX, 200 - 6 + 4)
        XCTAssertEqual(inset.alignmentRect(forFrame: inset.frame).minX, 6)
        XCTAssertEqual(inset.alignmentRect(forFrame: inset.frame).maxX, 200 - 6)
    }

    // Without a style's margin the frame, not the alignment rect, is placed.
    func testTheDefaultPlacementIgnoresTheAlignmentRect() {
        let inset = InsetView(frame: NSRect(x: 0, y: 0, width: 50, height: 22))
        inset.insets = NSEdgeInsets(top: 0, left: -1, bottom: 0, right: 4)
        control.topAccessoryBandHeight = 30
        control.topAccessoryView = inset
        XCTAssertEqual(inset.frame.minX, 8)
        XCTAssertEqual(inset.frame.width, 200 - 16)
    }

    // Changing the style moves the view to where the new style puts it.
    func testChangingTheStyleMovesTheView() throws {
        guard #available(macOS 27, *) else {
            throw XCTSkip("The track is new in macOS 27")
        }
        control.topAccessoryBandHeight = 30
        control.topAccessoryView = accessory
        XCTAssertEqual(accessory.frame.minX, 8)
        control.style = PSMTahoeTabStyle()
        XCTAssertEqual(accessory.frame.minX, 6)
        control.style = PSMYosemiteTabStyle()
        XCTAssertEqual(accessory.frame.minX, 8)
    }

    // A horizontal bar has no room for it.
    func testHiddenOnAHorizontalBar() {
        control.topAccessoryBandHeight = 30
        control.topAccessoryView = accessory
        control.orientation = .horizontalOrientation
        XCTAssertTrue(accessory.isHidden)
        control.orientation = .verticalOrientation
        XCTAssertFalse(accessory.isHidden)
    }

    func testReplacingRemovesTheOldView() {
        control.topAccessoryBandHeight = 30
        control.topAccessoryView = accessory
        control.topAccessoryView = nil
        XCTAssertNil(accessory.superview)
    }
}

// A view whose content is inset from its frame.
private final class InsetView: NSView {
    var insets = NSEdgeInsetsZero

    override var alignmentRectInsets: NSEdgeInsets {
        return insets
    }
}
