//
//  SeparateColorsToggleResetTests.swift
//  ModernTests
//
//  When a program changes a color with an escape sequence (OSC 12 for the
//  cursor color, for example), the session remembers the profile's colors
//  and its “Use separate colors for light and dark mode” setting so that a
//  reset (OSC 112 and the like) puts them back.
//  A reset must give the colors and the setting the session's profile has at
//  the time of the reset, including after the user toggles the setting in
//  Settings while the program's colors are in effect, and the session must
//  follow the profile's setting afterwards.
//

import XCTest
@testable import iTerm2SharedARC

final class SeparateColorsToggleResetTests: XCTestCase {
    private var sharedGuids = [String]()
    private var sessions = [PTYSession]()

    private let baseColor = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)
    private let lightColor = NSColor(srgbRed: 0.7, green: 0.6, blue: 0.5, alpha: 1)
    private let darkColor = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.1, alpha: 1)
    private let escapeColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)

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

    private var cursorBaseKey: String { KEY_CURSOR_COLOR }
    private var cursorLightKey: String { KEY_CURSOR_COLOR + COLORS_LIGHT_MODE_SUFFIX }
    private var cursorDarkKey: String { KEY_CURSOR_COLOR + COLORS_DARK_MODE_SUFFIX }

    // A new shared profile whose cursor color is `baseColor`, `lightColor`
    // and `darkColor` in its base, Light and Dark variants, with separate
    // colors on or off as `separate` says, and a session using it.
    private func makeSession(separate: Bool) -> (String, PTYSession) {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "SeparateColorsToggleResetTests \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        profile[cursorBaseKey] = ITAddressBookMgr.encode(baseColor)
        profile[cursorLightKey] = ITAddressBookMgr.encode(lightColor)
        profile[cursorDarkKey] = ITAddressBookMgr.encode(darkColor)
        profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = separate
        ProfileModel.sharedInstance().addBookmark(profile)
        sharedGuids.append(guid)

        let session = PTYSession(synthetic: false)!
        session.profile = ProfileModel.sharedInstance().bookmark(withGuid: guid)
        sessions.append(session)
        return (guid, session)
    }

    // Toggles the setting in the shared profile as Settings does and has the
    // session reload.
    private func setSharedSeparate(_ separate: Bool, guid: String, session: PTYSession) {
        var profile = ProfileModel.sharedInstance().bookmark(withGuid: guid)!
        profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = separate
        ProfileModel.sharedInstance().setBookmark(profile, withGuid: guid)
        session.reloadProfile()
    }

    private func sessionSeparate(_ session: PTYSession) -> Bool {
        return iTermProfilePreferences.bool(forKey: KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE,
                                            inProfile: session.profile)
    }

    private func resetCursor(_ session: PTYSession) {
        _ = session.screenResetColor(withColorMapKey: kColorMapCursor,
                                     profileKey: KEY_CURSOR_COLOR,
                                     dark: false)
    }

    // Colors go through a dictionary and a color space conversion, so
    // components are compared with a tolerance.
    private func assertColor(_ session: PTYSession,
                             key: String,
                             equals expected: NSColor,
                             _ message: String,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        guard let e = expected.usingColorSpace(.sRGB) else {
            XCTFail("Could not convert the expected color", file: file, line: line)
            return
        }
        guard let dict = session.profile?[key] as? [AnyHashable: Any],
              let a = ITAddressBookMgr.decodeColor(dict)?.usingColorSpace(.sRGB) else {
            XCTFail("No \(key) in the session's profile. " + message, file: file, line: line)
            return
        }
        let matches = abs(a.redComponent - e.redComponent) < 0.01 &&
            abs(a.greenComponent - e.greenComponent) < 0.01 &&
            abs(a.blueComponent - e.blueComponent) < 0.01
        XCTAssertTrue(matches, "\(key) is \(a), expected \(e). " + message, file: file, line: line)
    }

    private func assertProfileCursorColors(_ session: PTYSession,
                                           _ message: String,
                                           file: StaticString = #filePath,
                                           line: UInt = #line) {
        assertColor(session, key: cursorBaseKey, equals: baseColor, message, file: file, line: line)
        assertColor(session, key: cursorLightKey, equals: lightColor, message, file: file, line: line)
        assertColor(session, key: cursorDarkKey, equals: darkColor, message, file: file, line: line)
    }

    // MARK: - One color set by an escape sequence

    private func checkSingleColorReset(initiallySeparate: Bool) {
        let (guid, session) = makeSession(separate: initiallySeparate)
        _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)

        setSharedSeparate(!initiallySeparate, guid: guid, session: session)
        resetCursor(session)

        XCTAssertEqual(sessionSeparate(session), !initiallySeparate,
                       "The reset gives the setting the profile has now")
        assertProfileCursorColors(session, "The reset gives the profile's cursor colors")

        setSharedSeparate(initiallySeparate, guid: guid, session: session)
        XCTAssertEqual(sessionSeparate(session), initiallySeparate,
                       "After the reset the session follows the profile's setting again")
    }

    func testSingleColorResetAfterTurningSeparateColorsOn() {
        checkSingleColorReset(initiallySeparate: false)
    }

    func testSingleColorResetAfterTurningSeparateColorsOff() {
        checkSingleColorReset(initiallySeparate: true)
    }

    // Control: with no toggle, the reset gives the profile's setting and
    // colors.
    func testSingleColorResetWithoutAToggle() {
        for separate in [false, true] {
            let (_, session) = makeSession(separate: separate)
            _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)
            resetCursor(session)
            XCTAssertEqual(sessionSeparate(session), separate)
            assertProfileCursorColors(session, "separate=\(separate)")
        }
    }
}
