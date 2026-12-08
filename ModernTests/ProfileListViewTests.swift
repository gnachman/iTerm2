//
//  ProfileListViewTests.swift
//  ModernTests
//
//  The profile list with its tags beside it, as the Profiles window and both Settings windows
//  show it.
//

import XCTest
@testable import iTerm2SharedARC

/// Counts the times its restorable state is invalidated.
private final class RestorableStateWindow: NSWindow {
    var invalidations = 0

    override func invalidateRestorableState() {
        invalidations += 1
        super.invalidateRestorableState()
    }
}

final class ProfileListViewTests: XCTestCase {
    /// Dragging the divider beside visible tags changes their saved width (tagsFraction), so the
    /// window saves its state again.
    func testResizingVisibleTagsInvalidatesRestorableState() throws {
        let model = SettingsTestPanel.makeProfileModel()
        let list = try XCTUnwrap(ProfileListView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), model: model))
        let window = RestorableStateWindow(contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 400),
                                           styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {
            window.close()
        }
        window.contentView = list
        // Laid out before and after opening them, so later changes are the divider's alone.
        window.layoutIfNeeded()
        list.setTagsOpen(true, animated: false)
        window.layoutIfNeeded()
        XCTAssertTrue(list.tagsVisible)
        let before = list.tagsFraction
        window.invalidations = 0
        list.tagsSplitView.setPosition(list.tagsSplitView.subviews[0].frame.width + 50, ofDividerAt: 0)
        window.layoutIfNeeded()
        XCTAssertTrue(list.tagsVisible)
        XCTAssertNotEqual(list.tagsFraction, before)
        XCTAssertGreaterThan(window.invalidations, 0)
    }
}
