//
//  ProfileSwitchColorBaselineTests.swift
//  ModernTests
//
//  When a program changes a color with an escape sequence (OSC 12, OSC 6 and the like), the session
//  remembers the profile's color so that a later reset (OSC 112, or clearing the tab color) can put
//  it back. These tests switch the session to a different profile between the change and the reset
//  and check that the reset gives the new profile's color, not the color of the profile the session
//  had when the escape sequence ran. Repairing a restored session whose profile no longer exists
//  also replaces the session's profile, so it is tested the same way.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfileSwitchColorBaselineTests: XCTestCase {
    private var fixture: TerminalWindowTestFixture!
    private var session: PTYSession!
    private let escapeColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    // An unusual color that no stock profile uses for the cursor or the tab.
    private let secondProfileColor = NSColor(srgbRed: 0.3, green: 0.6, blue: 0.9, alpha: 1)

    override func setUp() {
        super.setUp()
        fixture = TerminalWindowTestFixture()
        session = fixture.terminal.currentSession()
        XCTAssertNotNil(session)
    }

    override func tearDown() {
        fixture.close()
        fixture = nil
        session = nil
        super.tearDown()
    }

    private func profileColor(_ key: String) -> NSColor? {
        guard let dict = session.profile?[key] as? [AnyHashable: Any] else {
            return nil
        }
        return ITAddressBookMgr.decodeColor(dict)
    }

    // Colors go through a dictionary and a color space conversion on the way into the profile and
    // back, so compare components with a tolerance rather than exact values.
    private func assertColor(_ actual: NSColor?, equals expected: NSColor, _ message: String = "",
                             file: StaticString = #filePath, line: UInt = #line) {
        guard let a = actual?.usingColorSpace(.sRGB), let e = expected.usingColorSpace(.sRGB) else {
            XCTFail("Missing color or could not convert to sRGB. " + message, file: file, line: line)
            return
        }
        XCTAssertEqual(a.redComponent, e.redComponent, accuracy: 0.01, message, file: file, line: line)
        XCTAssertEqual(a.greenComponent, e.greenComponent, accuracy: 0.01, message, file: file, line: line)
        XCTAssertEqual(a.blueComponent, e.blueComponent, accuracy: 0.01, message, file: file, line: line)
    }

    // A second profile, distinct from the session's (its own GUID and no original GUID), whose
    // values are the session's current ones except for the given overrides. Every appearance
    // variant of each overridden base key is written so the test does not depend on whether the
    // profile uses separate light and dark colors.
    private func secondProfile(overriding overrides: [String: Any]) -> [AnyHashable: Any] {
        var profile = session.profile ?? [:]
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        profile[KEY_GUID] = UUID().uuidString
        profile[KEY_NAME] = "Second profile"
        for (baseKey, value) in overrides {
            for key in iTermProfilePreferences.colorVariantKeys(forBaseKey: baseKey) {
                profile[key] = value
            }
        }
        return profile
    }

    func testCursorColorResetAfterProfileSwitchRestoresNewProfilesColor() {
        _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)
        assertColor(profileColor(KEY_CURSOR_COLOR), equals: escapeColor)

        let second = secondProfile(overriding: [KEY_CURSOR_COLOR: ITAddressBookMgr.encode(secondProfileColor)])
        XCTAssertTrue(session.setProfile(second, preservingName: false))
        assertColor(profileColor(KEY_CURSOR_COLOR), equals: secondProfileColor,
                    "switching profiles takes the new profile's cursor color")

        _ = session.screenResetColor(withColorMapKey: kColorMapCursor,
                                     profileKey: KEY_CURSOR_COLOR,
                                     dark: false)

        assertColor(profileColor(KEY_CURSOR_COLOR), equals: secondProfileColor,
                    "a reset after a profile switch must give the new profile's color")
    }

    func testTabColorClearAfterProfileSwitchRestoresNewProfilesColor() {
        session.screenSetCurrentTabColor(escapeColor)
        assertColor(session.tabColor, equals: escapeColor)

        var second = secondProfile(overriding: [KEY_TAB_COLOR: ITAddressBookMgr.encode(secondProfileColor)])
        for key in iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_USE_TAB_COLOR) {
            second[key] = true
        }
        XCTAssertTrue(session.setProfile(second, preservingName: false))
        assertColor(session.tabColor, equals: secondProfileColor,
                    "switching profiles takes the new profile's tab color")

        session.screenSetCurrentTabColor(nil)

        assertColor(session.tabColor, equals: secondProfileColor,
                    "clearing the tab color after a profile switch must give the new profile's color")
    }

    // A session restored from an arrangement whose profile no longer exists offers to repair the
    // arrangement. Repairing it replaces the session's profile with a same-named one, so a color
    // reset afterwards must give the replacement profile's color.
    func testCursorColorResetAfterRepairingSavedArrangementRestoresNewProfilesColor() {
        let savedSuppression = iTermAdvancedSettingsModel.noSyncSuppressMissingProfileInArrangementWarning()
        iTermAdvancedSettingsModel.setNoSyncSuppressMissingProfileInArrangementWarning(false)
        defer {
            iTermAdvancedSettingsModel.setNoSyncSuppressMissingProfileInArrangementWarning(savedSuppression)
        }
        let missingGUID = UUID().uuidString
        session.naggingController.arrangement(withName: "Arrangement", missingProfileNamed: "Missing", guid: missingGUID)
        XCTAssertEqual(session.naggingController.missingSavedArrangementProfileGUID, missingGUID)

        _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)
        assertColor(profileColor(KEY_CURSOR_COLOR), equals: escapeColor)

        let repaired = secondProfile(overriding: [KEY_CURSOR_COLOR: ITAddressBookMgr.encode(secondProfileColor)])
        NotificationCenter.default.post(name: NSNotification.Name("PTYSessionDidRepairSavedArrangement"),
                                        object: missingGUID,
                                        userInfo: ["new profile": repaired])
        assertColor(profileColor(KEY_CURSOR_COLOR), equals: secondProfileColor,
                    "repairing the arrangement takes the replacement profile's cursor color")

        _ = session.screenResetColor(withColorMapKey: kColorMapCursor,
                                     profileKey: KEY_CURSOR_COLOR,
                                     dark: false)

        assertColor(profileColor(KEY_CURSOR_COLOR), equals: secondProfileColor,
                    "a reset after repairing the arrangement must give the replacement profile's color")
    }

    // XTPOPCOLORS after a profile switch saves the new profile's colors, so a reset after the pop
    // gives the new profile's color.
    func testForegroundResetAfterProfileSwitchAndColorPopRestoresNewProfilesColor() throws {
        _ = session.screenSetColor(escapeColor, profileKey: KEY_FOREGROUND_COLOR)

        let second = secondProfile(overriding: [KEY_FOREGROUND_COLOR: ITAddressBookMgr.encode(secondProfileColor)])
        XCTAssertTrue(session.setProfile(second, preservingName: false))
        assertColor(profileColor(KEY_FOREGROUND_COLOR), equals: secondProfileColor)

        let pushed = iTermColorMap()
        pushed.setColor(escapeColor, forKey: kColorMapForeground)
        session.screenRestoreColors(from: try XCTUnwrap(pushed.savedColorsSlot()))
        assertColor(profileColor(KEY_FOREGROUND_COLOR), equals: escapeColor)

        _ = session.screenResetColor(withColorMapKey: kColorMapForeground,
                                     profileKey: KEY_FOREGROUND_COLOR,
                                     dark: false)

        assertColor(profileColor(KEY_FOREGROUND_COLOR), equals: secondProfileColor,
                    "a reset after the pop must give the new profile's color")
    }

    // Switching to another profile and back, then resetting, gives the first profile's color.
    func testCursorColorResetAfterSwitchingAwayAndBackRestoresFirstProfilesColor() throws {
        let first = try XCTUnwrap(session.profile)
        let firstCursorColor = try XCTUnwrap(profileColor(KEY_CURSOR_COLOR))
        _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)

        let second = secondProfile(overriding: [KEY_CURSOR_COLOR: ITAddressBookMgr.encode(secondProfileColor)])
        XCTAssertTrue(session.setProfile(second, preservingName: false))
        XCTAssertTrue(session.setProfile(first, preservingName: false))
        assertColor(profileColor(KEY_CURSOR_COLOR), equals: firstCursorColor)

        _ = session.screenResetColor(withColorMapKey: kColorMapCursor,
                                     profileKey: KEY_CURSOR_COLOR,
                                     dark: false)

        assertColor(profileColor(KEY_CURSOR_COLOR), equals: firstCursorColor,
                    "a reset after switching back must give the first profile's color")
    }
}
