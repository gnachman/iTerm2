//
//  ColorRemovedByResetOverrideTests.swift
//  ModernTests
//
//  A program can set a color the session's profile lacks (a tab color with
//  OSC 6, a cursor color with OSC 12) and later reset it, which removes the
//  color from the session's profile again. The session's profile and the
//  shared profile then agree that the color is absent, so the session must
//  follow the shared profile for that color again: when the user later adds
//  the color to the profile in Settings, the session shows it too.
//

import XCTest
@testable import iTerm2SharedARC

final class ColorRemovedByResetOverrideTests: XCTestCase {
    private var sharedGuids = [String]()
    private var sessions = [PTYSession]()

    private let escapeColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    private let profileColor = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)
    private let editedColor = NSColor(srgbRed: 0.3, green: 0.6, blue: 0.9, alpha: 1)

    override func tearDown() {
        for session in sessions {
            if session.isDivorced, let guid = session.profile?[KEY_GUID] as? String {
                ProfileModel.sessionsInstance().removeProfile(withGuid: guid)
            }
        }
        for guid in sharedGuids {
            ProfileModel.sharedInstance().removeProfile(withGuid: guid)
        }
        super.tearDown()
    }

    private var tabColorKeys: [String] {
        return iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_TAB_COLOR)
    }

    private var useTabColorKeys: [String] {
        return iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_USE_TAB_COLOR)
    }

    private var cursorKeys: [String] {
        return iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_CURSOR_COLOR)
    }

    // A new shared profile, made from the default profile, that has none of
    // `removedKeys` and has `addedValues`, and a session using it.
    private func makeSession(removing removedKeys: [String],
                             adding addedValues: [String: Any] = [:]) -> (String, PTYSession) {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "ColorRemovedByResetOverrideTests \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        for key in removedKeys {
            profile.removeValue(forKey: key)
        }
        for (key, value) in addedValues {
            profile[key] = value
        }
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuids.append(guid)

        let session = PTYSession(synthetic: false)!
        session.profile = ProfileModel.sharedInstance().bookmark(withGuid: guid)
        sessions.append(session)
        return (guid, session)
    }

    // Changes the shared profile as Settings does and has the session reload.
    private func editShared(guid: String, values: [String: Any], session: PTYSession) {
        var profile = ProfileModel.sharedInstance().bookmark(withGuid: guid)!
        for (key, value) in values {
            profile[key] = value
        }
        ProfileModel.sharedInstance().setBookmark(profile, withGuid: guid)
        session.reloadProfile()
    }

    private func encodedValues(_ color: NSColor, keys: [String]) -> [String: Any] {
        let encoded = ITAddressBookMgr.encode(color) as Any
        return Dictionary(uniqueKeysWithValues: keys.map { ($0, encoded) })
    }

    // Colors go through a dictionary and a color space conversion, so
    // components are compared with a tolerance.
    private func assertColor(_ actual: NSColor?,
                             equals expected: NSColor,
                             _ message: String,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        guard let a = actual?.usingColorSpace(.sRGB), let e = expected.usingColorSpace(.sRGB) else {
            XCTFail("Missing color. " + message, file: file, line: line)
            return
        }
        let matches = abs(a.redComponent - e.redComponent) < 0.01 &&
            abs(a.greenComponent - e.greenComponent) < 0.01 &&
            abs(a.blueComponent - e.blueComponent) < 0.01
        XCTAssertTrue(matches, "Color is \(a), expected \(e). " + message, file: file, line: line)
    }

    private func storedColor(_ session: PTYSession, _ key: String) -> NSColor? {
        guard let dict = session.profile?[key] as? [AnyHashable: Any] else {
            return nil
        }
        return ITAddressBookMgr.decodeColor(dict)
    }

    // The profile has no tab color. A program sets one and clears it, and the
    // user then gives the profile a tab color in Settings. The session shows
    // the profile's new tab color.
    func testTabColorAddedInSettingsAfterProgramSetAndClearedIt() {
        let (guid, session) = makeSession(removing: tabColorKeys + useTabColorKeys)
        session.screenSetCurrentTabColor(escapeColor)
        assertColor(session.tabColor, equals: escapeColor, "The program's tab color is in effect")
        session.screenSetCurrentTabColor(nil)
        XCTAssertNil(storedColor(session, KEY_TAB_COLOR),
                     "Clearing the tab color removes it from the session's profile")

        var values = encodedValues(editedColor, keys: tabColorKeys)
        for key in useTabColorKeys {
            values[key] = true
        }
        editShared(guid: guid, values: values, session: session)

        assertColor(storedColor(session, KEY_TAB_COLOR), equals: editedColor,
                    "The session's profile takes the tab color added in Settings")
        assertColor(session.tabColor, equals: editedColor,
                    "The session shows the tab color added in Settings")
    }

    // The same for a cursor color that the profile lacks: a program sets it
    // with OSC 12 and resets it with OSC 112, and the user then adds a cursor
    // color to the profile.
    func testCursorColorAddedInSettingsAfterProgramSetAndResetIt() {
        let (guid, session) = makeSession(removing: cursorKeys)
        _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)
        assertColor(storedColor(session, KEY_CURSOR_COLOR), equals: escapeColor,
                    "The program's cursor color is in effect")
        _ = session.screenResetColor(withColorMapKey: kColorMapCursor,
                                     profileKey: KEY_CURSOR_COLOR,
                                     dark: false)
        for key in cursorKeys {
            XCTAssertNil(storedColor(session, key), "The reset removes \(key) from the session's profile")
        }

        editShared(guid: guid, values: encodedValues(editedColor, keys: cursorKeys), session: session)

        for key in cursorKeys {
            assertColor(storedColor(session, key), equals: editedColor,
                        "The session's \(key) is the one added in Settings")
        }
    }

    // A color the session itself removed while the shared profile has one
    // stays removed when the shared profile's color is edited, because the
    // two profiles disagree about it.
    func testColorRemovedForThisSessionAloneStaysRemovedAfterAnEditInSettings() {
        var added = encodedValues(profileColor, keys: tabColorKeys)
        for key in useTabColorKeys {
            added[key] = true
        }
        let (guid, session) = makeSession(removing: [], adding: added)
        assertColor(storedColor(session, KEY_TAB_COLOR), equals: profileColor,
                    "The session starts with the profile's tab color")

        let removal = Dictionary(uniqueKeysWithValues: tabColorKeys.map { ($0, NSNull() as Any) })
        session.setSessionSpecificProfileValues(removal)
        XCTAssertNil(storedColor(session, KEY_TAB_COLOR), "The session removed its tab color")

        editShared(guid: guid, values: encodedValues(editedColor, keys: tabColorKeys), session: session)

        XCTAssertNil(storedColor(session, KEY_TAB_COLOR),
                     "The session keeps its own choice to have no tab color")
    }

    // A guard for the opposite direction: a tab color a program set, which
    // the profile lacks, stays in effect when the user changes an unrelated
    // setting of the profile in Settings, because the session's profile has
    // the color and the shared profile does not.
    func testProgramTabColorTheProfileLacksSurvivesAnUnrelatedEditInSettings() {
        let (guid, session) = makeSession(removing: tabColorKeys + useTabColorKeys)
        session.screenSetCurrentTabColor(escapeColor)
        assertColor(session.tabColor, equals: escapeColor, "The program's tab color is in effect")

        let blinking = iTermProfilePreferences.bool(forKey: KEY_BLINKING_CURSOR,
                                                    inProfile: ProfileModel.sharedInstance().bookmark(withGuid: guid))
        editShared(guid: guid, values: [KEY_BLINKING_CURSOR: !blinking], session: session)

        assertColor(storedColor(session, KEY_TAB_COLOR), equals: escapeColor,
                    "The session's profile keeps the program's tab color")
        assertColor(session.tabColor, equals: escapeColor,
                    "The session still shows the program's tab color")
    }
}
