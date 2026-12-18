//
//  SharedProfileEditColorBaselineTests.swift
//  ModernTests
//
//  When a program changes a color with an escape sequence (OSC 12 and the
//  like), the session remembers the profile's color so that a later reset
//  (OSC 112) can put it back. If the user edits that color in the session's
//  profile in Settings while the program's color is in effect, the reset must
//  give the edited color, and the session must follow the profile for that
//  color again afterwards.
//

import XCTest
@testable import iTerm2SharedARC

final class SharedProfileEditColorBaselineTests: XCTestCase {
    private var sharedGuids = [String]()
    private var sessions = [PTYSession]()

    private let profileColor = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)
    private let escapeColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    private let editedColor = NSColor(srgbRed: 0.3, green: 0.6, blue: 0.9, alpha: 1)
    private let laterColor = NSColor(srgbRed: 0.8, green: 0.4, blue: 0.2, alpha: 1)
    private let editSessionColor = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.1, alpha: 1)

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

    private var cursorKeys: [String] {
        return iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_CURSOR_COLOR)
    }

    private func values(_ color: NSColor) -> [String: Any] {
        let encoded = ITAddressBookMgr.encode(color) as Any
        return Dictionary(uniqueKeysWithValues: cursorKeys.map { ($0, encoded) })
    }

    // A new shared profile whose cursor color, in every appearance variant,
    // is `profileColor`, and a session using it.
    private func makeSession() -> (String, PTYSession) {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "SharedProfileEditColorBaselineTests \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        for (key, value) in values(profileColor) {
            profile[key] = value
        }
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuids.append(guid)

        let session = PTYSession(synthetic: false)!
        session.profile = ProfileModel.sharedInstance().bookmark(withGuid: guid)
        sessions.append(session)
        return (guid, session)
    }

    // Edits the shared profile as Settings does and has the session reload.
    private func editShared(guid: String, cursorColor: NSColor, session: PTYSession) {
        var profile = ProfileModel.sharedInstance().bookmark(withGuid: guid)!
        for (key, value) in values(cursorColor) {
            profile[key] = value
        }
        ProfileModel.sharedInstance().setBookmark(profile, withGuid: guid)
        session.reloadProfile()
    }

    private func reset(_ session: PTYSession) {
        _ = session.screenResetColor(withColorMapKey: kColorMapCursor,
                                     profileKey: KEY_CURSOR_COLOR,
                                     dark: false)
    }

    // Checks every appearance variant of the session's cursor color. Colors
    // go through a dictionary and a color space conversion, so components are
    // compared with a tolerance.
    private func assertCursorColor(_ session: PTYSession,
                                   equals expected: NSColor,
                                   _ message: String,
                                   file: StaticString = #filePath,
                                   line: UInt = #line) {
        guard let e = expected.usingColorSpace(.sRGB) else {
            XCTFail("Could not convert the expected color", file: file, line: line)
            return
        }
        for key in cursorKeys {
            guard let dict = session.profile?[key] as? [AnyHashable: Any],
                  let a = ITAddressBookMgr.decodeColor(dict)?.usingColorSpace(.sRGB) else {
                XCTFail("No \(key) in the session's profile. " + message, file: file, line: line)
                continue
            }
            let matches = abs(a.redComponent - e.redComponent) < 0.01 &&
                abs(a.greenComponent - e.greenComponent) < 0.01 &&
                abs(a.blueComponent - e.blueComponent) < 0.01
            XCTAssertTrue(matches, "\(key) is \(a), expected \(e). " + message, file: file, line: line)
        }
    }

    func testResetAfterEditingTheColorInSettingsGivesTheEditedColor() {
        let (guid, session) = makeSession()
        _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)
        assertCursorColor(session, equals: escapeColor, "The program's color is in effect")

        editShared(guid: guid, cursorColor: editedColor, session: session)
        assertCursorColor(session, equals: escapeColor,
                          "The program's color stays in effect after the edit")

        reset(session)
        assertCursorColor(session, equals: editedColor,
                          "A reset gives the color the profile has now")

        editShared(guid: guid, cursorColor: laterColor, session: session)
        assertCursorColor(session, equals: laterColor,
                          "After the reset the session follows the profile's color again")
    }

    // Two edits while the program's color is in effect: the reset gives the
    // last one.
    func testResetAfterTwoEditsGivesTheLastEdit() {
        let (guid, session) = makeSession()
        _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)
        editShared(guid: guid, cursorColor: editedColor, session: session)
        editShared(guid: guid, cursorColor: laterColor, session: session)

        reset(session)
        assertCursorColor(session, equals: laterColor,
                          "A reset gives the color of the last edit")
    }

    // The tab color has its own reset (clearing it with OSC 6) and keeps its
    // remembered values in the same place.
    func testClearingTheTabColorAfterEditingItInSettingsGivesTheEditedColor() {
        let (guid, session) = makeSession()
        session.screenSetCurrentTabColor(escapeColor)

        var profile = ProfileModel.sharedInstance().bookmark(withGuid: guid)!
        for key in iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_TAB_COLOR) {
            profile[key] = ITAddressBookMgr.encode(editedColor)
        }
        for key in iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_USE_TAB_COLOR) {
            profile[key] = true
        }
        ProfileModel.sharedInstance().setBookmark(profile, withGuid: guid)
        session.reloadProfile()

        session.screenSetCurrentTabColor(nil)
        guard let actual = session.tabColor?.usingColorSpace(.sRGB),
              let expected = editedColor.usingColorSpace(.sRGB) else {
            XCTFail("Clearing the tab color left no tab color, although the profile has one now")
            return
        }
        XCTAssertEqual(actual.redComponent, expected.redComponent, accuracy: 0.01)
        XCTAssertEqual(actual.greenComponent, expected.greenComponent, accuracy: 0.01)
        XCTAssertEqual(actual.blueComponent, expected.blueComponent, accuracy: 0.01)
    }

    // A color set for this session alone (Edit Session) before the program
    // changed it is what a reset gives back, whatever happens to the shared
    // profile meanwhile. It checks that a shared profile edit does not replace
    // a color the session set for itself.
    func testResetGivesBackTheSessionsOwnColorDespiteAnEditInSettings() {
        let (guid, session) = makeSession()
        session.setSessionSpecificProfileValues(values(editSessionColor))
        assertCursorColor(session, equals: editSessionColor, "The session has its own color")

        _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)
        editShared(guid: guid, cursorColor: editedColor, session: session)

        reset(session)
        assertCursorColor(session, equals: editSessionColor,
                          "A reset gives back the session's own color")
    }
}
