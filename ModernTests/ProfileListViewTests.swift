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

/// Counts the times it's saved.
private final class FlushCountingProfileModel: ProfileModel {
    var flushes = 0

    override func flush() {
        flushes += 1
        super.flush()
    }
}

final class ProfileListViewTests: XCTestCase {
    /// Undoing a move of profiles in the list saves the order it restores, as the move saved its
    /// own (else the moved order comes back after a relaunch).
    func testRestoringARowOrderSavesIt() throws {
        let model = try XCTUnwrap(FlushCountingProfileModel(name: "ProfileListViewTests"))
        for name in ["A", "B", "C"] {
            model.addBookmark([KEY_GUID: name, KEY_NAME: name])
        }
        let list = try XCTUnwrap(ProfileListView(frame: NSRect(x: 0, y: 0, width: 600, height: 400), model: model))
        let order: NSDictionary = ["guids": ["C", "A", "B"]]
        let before = model.flushes
        list.perform(NSSelectorFromString("setRowOrder:"), with: order)
        XCTAssertEqual((0..<3).map { model.profile(at: Int32($0))?[KEY_GUID] as? String }, ["C", "A", "B"])
        XCTAssertGreaterThan(model.flushes, before)
    }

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
