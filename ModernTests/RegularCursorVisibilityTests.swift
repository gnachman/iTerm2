//
//  RegularCursorVisibilityTests.swift
//  ModernTests
//
//  In copy mode only the copy mode cursor is drawn. The GPU renderer's per-frame state and the
//  legacy renderer both decide through iTermRegularCursorVisibility whether the regular cursor
//  is drawn; when it is not, the GPU renderer also leaves out the cursor's shadow, the hollow box
//  of a window that is not key, the key at a password prompt and the recoloring of the character
//  under a block cursor, which are all drawn only for a visible cursor.
//

import XCTest
@testable import iTerm2SharedARC

final class RegularCursorVisibilityTests: XCTestCase {
    func testCopyModeHidesTheRegularCursor() {
        XCTAssertFalse(RegularCursorVisibility.isVisible(true, inCopyMode: true))
    }

    func testOutsideCopyModeTheOtherConditionsDecide() {
        XCTAssertTrue(RegularCursorVisibility.isVisible(true, inCopyMode: false))
        XCTAssertFalse(RegularCursorVisibility.isVisible(false, inCopyMode: false))
        XCTAssertFalse(RegularCursorVisibility.isVisible(false, inCopyMode: true))
    }
}
