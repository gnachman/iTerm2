//
//  ProfileSettingsTargetTests.swift
//  ModernTests
//
//  When a session reveals one of its settings, it edits its own (divorced) profile only if it
//  overrides that setting.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfileSettingsTargetTests: XCTestCase {
    func testEditsSessionProfileOnlyWhenItOverridesTheSetting() {
        XCTAssertTrue(ProfileSettingsTarget.editsSessionProfile(isDivorced: true,
                                                                overriddenKeys: [KEY_DISABLE_WINDOW_RESIZING],
                                                                keys: [KEY_DISABLE_WINDOW_RESIZING]))
    }

    func testOverridingOtherSettingsDoesNotCount() {
        // Overriding the status bar doesn't make revealing Disable Window Resizing edit the
        // session's own profile.
        XCTAssertFalse(ProfileSettingsTarget.editsSessionProfile(isDivorced: true,
                                                                 overriddenKeys: [KEY_STATUS_BAR_LAYOUT, KEY_SHOW_STATUS_BAR],
                                                                 keys: [KEY_DISABLE_WINDOW_RESIZING]))
    }

    func testNotDivorcedEditsTheOriginalProfile() {
        XCTAssertFalse(ProfileSettingsTarget.editsSessionProfile(isDivorced: false,
                                                                 overriddenKeys: [KEY_DISABLE_WINDOW_RESIZING],
                                                                 keys: [KEY_DISABLE_WINDOW_RESIZING]))
    }

    func testAnyOfSeveralKeys() {
        // The status bar settings editor edits the session's profile if it overrides either key.
        let keys = [KEY_STATUS_BAR_LAYOUT, KEY_SHOW_STATUS_BAR]
        XCTAssertTrue(ProfileSettingsTarget.editsSessionProfile(isDivorced: true,
                                                                overriddenKeys: [KEY_SHOW_STATUS_BAR],
                                                                keys: keys))
        XCTAssertFalse(ProfileSettingsTarget.editsSessionProfile(isDivorced: true,
                                                                 overriddenKeys: [],
                                                                 keys: keys))
    }
}
