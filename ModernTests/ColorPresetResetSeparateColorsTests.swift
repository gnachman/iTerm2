//
//  ColorPresetResetSeparateColorsTests.swift
//  ModernTests
//
//  A program can apply a color preset with OSC 1337 ; SetColors=preset=NAME.
//  A preset can turn the “Use separate colors for light and dark mode”
//  setting on or off for the session: “Regular” has separate colors and
//  “Dark Background” does not. The program can then reset colors one at a
//  time (OSC 104, 110, 111, 112, 117 and 119 reset the 16 ANSI colors, the
//  foreground, background, cursor, selection and selected text colors).
//
//  These tests check what the session displays, through the function the
//  color loading uses for drawing, in both appearances:
//  - each reset shows the profile's color for the color it resets, even
//    while the preset's setting is still in effect;
//  - once every color a program can reset has been reset, the session puts
//    back the profile's setting and the profile's other colors (bold, link,
//    badge and the like), so the session looks like the profile again.
//

import XCTest
@testable import iTerm2SharedARC

final class ColorPresetResetSeparateColorsTests: XCTestCase {
    private var sharedGuids = [String]()
    private var sessions = [PTYSession]()

    private let escapeColor = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
    private let editedColor = NSColor(srgbRed: 0.9, green: 0.1, blue: 0.8, alpha: 1)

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

    // MARK: - The profile's colors

    // Every color a preset sets except the tab color, which is drawn only
    // when the profile turns it on.
    private var colorKeys: [String] {
        return (0..<16).map { "Ansi \($0) Color" } +
            [KEY_FOREGROUND_COLOR, KEY_BACKGROUND_COLOR, KEY_BOLD_COLOR, KEY_LINK_COLOR,
             KEY_MATCH_COLOR, KEY_SELECTION_COLOR, KEY_SELECTED_TEXT_COLOR, KEY_CURSOR_COLOR,
             KEY_CURSOR_TEXT_COLOR, KEY_UNDERLINE_COLOR, KEY_CURSOR_GUIDE_COLOR, KEY_BADGE_COLOR]
    }

    // Distinct colors for the base, Light and Dark variants of each color,
    // none of them equal to a color of the presets the tests apply.
    private func baseColor(_ index: Int) -> NSColor {
        return NSColor(srgbRed: 0.05 + 0.01 * CGFloat(index), green: 0.3, blue: 0.5, alpha: 1)
    }

    private func lightColor(_ index: Int) -> NSColor {
        return NSColor(srgbRed: 0.4, green: 0.05 + 0.01 * CGFloat(index), blue: 0.6, alpha: 1)
    }

    private func darkColor(_ index: Int) -> NSColor {
        return NSColor(srgbRed: 0.7, green: 0.2, blue: 0.05 + 0.01 * CGFloat(index), alpha: 1)
    }

    // The color the profile made by makeSession shows for `key`.
    private func profileColor(_ key: String, separate: Bool, dark: Bool) -> NSColor {
        let index = colorKeys.firstIndex(of: key)!
        if !separate {
            return baseColor(index)
        }
        return dark ? darkColor(index) : lightColor(index)
    }

    // A new shared profile with separate colors on or off as `separate`
    // says, and a session using it. Every color has its base variant, and
    // its Light and Dark variants unless `baseOnly`. The colors in
    // `withoutBaseVariant` have only their Light and Dark variants.
    private func makeSession(separate: Bool,
                             baseOnly: Bool = false,
                             tabColor: Bool = true,
                             withoutBaseVariant: Set<String> = []) -> (String, PTYSession) {
        var profile = ProfileModel.sharedInstance().defaultBookmark() ?? [:]
        let guid = ProfileModel.freshGuid()!
        profile[KEY_GUID] = guid
        profile[KEY_NAME] = "ColorPresetResetSeparateColorsTests \(guid)"
        profile.removeValue(forKey: KEY_ORIGINAL_GUID)
        for (index, key) in colorKeys.enumerated() {
            profile[key] = ITAddressBookMgr.encode(baseColor(index))
            let lightKey = key + COLORS_LIGHT_MODE_SUFFIX
            let darkKey = key + COLORS_DARK_MODE_SUFFIX
            if baseOnly {
                profile.removeValue(forKey: lightKey)
                profile.removeValue(forKey: darkKey)
            } else {
                profile[lightKey] = ITAddressBookMgr.encode(lightColor(index))
                profile[darkKey] = ITAddressBookMgr.encode(darkColor(index))
            }
            if withoutBaseVariant.contains(key) {
                profile.removeValue(forKey: key)
            }
        }
        profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] = separate
        if !tabColor {
            for key in iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_TAB_COLOR) +
                        iTermProfilePreferences.colorVariantKeys(forBaseKey: KEY_USE_TAB_COLOR) {
                profile.removeValue(forKey: key)
            }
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

    // MARK: - Escape sequences

    // The color map keys that a program can reset, as the reset escape
    // sequences name them.
    private var resettableColorMapKeys: [Int32] {
        return [kColorMapForeground, kColorMapBackground, kColorMapCursor,
                kColorMapSelection, kColorMapSelectedText] +
            (0..<16).map { kColorMap8bitBase + Int32($0) }
    }

    // What a reset escape sequence for `colorMapKey` does in the session.
    private func reset(_ session: PTYSession, _ colorMapKey: Int32, dark: Bool = false) {
        guard let profileKey = session.screen.colorMap.profileKey(forColorMapKey: colorMapKey) else {
            XCTFail("No profile key for color map key \(colorMapKey)")
            return
        }
        _ = session.screenResetColor(withColorMapKey: colorMapKey,
                                     profileKey: profileKey,
                                     dark: dark)
    }

    private func resetAll(_ session: PTYSession, except excluded: Set<Int32> = []) {
        for key in resettableColorMapKeys where !excluded.contains(key) {
            reset(session, key)
        }
    }

    // MARK: - What the session shows

    private func sessionSeparate(_ session: PTYSession) -> Bool {
        return iTermProfilePreferences.bool(forKey: KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE,
                                            inProfile: session.profile)
    }

    // The color the session draws for `key` in the given appearance, read
    // the way the session's color loading reads it.
    private func displayed(_ session: PTYSession, _ key: String, dark: Bool) -> NSColor? {
        guard let profile = session.profile else {
            return nil
        }
        return iTermProfilePreferences.color(forKey: key, dark: dark, profile: profile)
    }

    private func matches(_ actual: NSColor?, _ expected: NSColor) -> Bool {
        guard let a = actual?.usingColorSpace(.sRGB), let e = expected.usingColorSpace(.sRGB) else {
            return false
        }
        return abs(a.redComponent - e.redComponent) < 0.01 &&
            abs(a.greenComponent - e.greenComponent) < 0.01 &&
            abs(a.blueComponent - e.blueComponent) < 0.01
    }

    private func assertDisplayed(_ session: PTYSession,
                                 _ key: String,
                                 dark: Bool,
                                 equals expected: NSColor,
                                 _ message: String,
                                 file: StaticString = #filePath,
                                 line: UInt = #line) {
        let actual = displayed(session, key, dark: dark)
        XCTAssertTrue(matches(actual, expected),
                      "\(key) in \(dark ? "dark" : "light") mode is \(String(describing: actual)), expected \(expected). " + message,
                      file: file, line: line)
    }

    // Checks that the session shows the profile's color for every color in
    // both appearances, and the profile's separate colors setting.
    private func assertLooksLikeProfile(_ session: PTYSession,
                                        separate: Bool,
                                        except excluded: Set<String> = [],
                                        _ message: String,
                                        file: StaticString = #filePath,
                                        line: UInt = #line) {
        XCTAssertEqual(sessionSeparate(session), separate,
                       "The session has the profile's separate colors setting. " + message,
                       file: file, line: line)
        for key in colorKeys where !excluded.contains(key) {
            for dark in [false, true] {
                assertDisplayed(session, key, dark: dark,
                                equals: profileColor(key, separate: separate, dark: dark),
                                message, file: file, line: line)
            }
        }
        // The color map is what drawing reads, loaded for the current
        // appearance.
        let dark = NSApp.effectiveAppearance.it_isDark
        for (mapKey, profileKey) in [(kColorMapForeground, KEY_FOREGROUND_COLOR),
                                     (kColorMapCursor, KEY_CURSOR_COLOR),
                                     (kColorMapBold, KEY_BOLD_COLOR)] where !excluded.contains(profileKey) {
            let actual = session.screen.colorMap.color(forKey: mapKey)
            let expected = profileColor(profileKey, separate: separate, dark: dark)
            XCTAssertTrue(matches(actual, expected),
                          "The color map's \(profileKey) is \(String(describing: actual)), expected \(expected). " + message,
                          file: file, line: line)
        }
    }

    // MARK: - Every resettable color reset after a preset that changes the setting

    // Scenario A: the profile has separate colors off, and “Regular” turns
    // them on.
    func testResettingEverythingAfterAPresetWithSeparateColorsShowsTheProfile() {
        let (_, session) = makeSession(separate: false)
        session.screenSelectColorPresetNamed("Regular")
        XCTAssertTrue(sessionSeparate(session), "The preset turns separate colors on")

        resetAll(session)
        assertLooksLikeProfile(session, separate: false, "After every reset")
    }

    // The mirror: the profile has separate colors on, and “Dark Background”
    // turns them off.
    func testResettingEverythingAfterAPresetWithoutSeparateColorsShowsTheProfile() {
        let (_, session) = makeSession(separate: true)
        session.screenSelectColorPresetNamed("Dark Background")
        XCTAssertFalse(sessionSeparate(session), "The preset turns separate colors off")

        resetAll(session)
        assertLooksLikeProfile(session, separate: true, "After every reset")
    }

    // Scenario B: the profile has only base colors, so the preset invents
    // the Light and Dark variants.
    func testResettingEverythingAfterAPresetShowsAProfileWithOnlyBaseColors() {
        let (_, session) = makeSession(separate: false, baseOnly: true)
        session.screenSelectColorPresetNamed("Regular")

        resetAll(session)
        assertLooksLikeProfile(session, separate: false, "After every reset")
        for key in colorKeys {
            XCTAssertNil(session.profile?[key + COLORS_LIGHT_MODE_SUFFIX],
                         "The Light variant the preset wrote for \(key) is gone")
            XCTAssertNil(session.profile?[key + COLORS_DARK_MODE_SUFFIX],
                         "The Dark variant the preset wrote for \(key) is gone")
        }
    }

    // MARK: - Some colors reset

    // Only the cursor is reset: the cursor shows the profile's color, the
    // preset's setting stays, and the other colors keep the preset's.
    func testResettingOnlyTheCursorAfterAPresetWithSeparateColors() {
        let (_, session) = makeSession(separate: false)
        session.screenSelectColorPresetNamed("Regular")
        let presetForeground = displayed(session, KEY_FOREGROUND_COLOR, dark: true)!

        reset(session, kColorMapCursor)

        XCTAssertTrue(sessionSeparate(session), "The preset's setting stays until every color is reset")
        for dark in [false, true] {
            assertDisplayed(session, KEY_CURSOR_COLOR, dark: dark,
                            equals: profileColor(KEY_CURSOR_COLOR, separate: false, dark: dark),
                            "The reset cursor shows the profile's color")
        }
        assertDisplayed(session, KEY_FOREGROUND_COLOR, dark: true, equals: presetForeground,
                        "The foreground keeps the preset's color")
    }

    // The mirror: the session has one color per color, so the reset cursor
    // shows the profile's color for the appearance in effect at the reset.
    // With only one key to draw from, that color does not follow a later
    // change of appearance; the profile's separate light and dark colors come
    // back only when every color a program can reset has been reset.
    func testResettingOnlyTheCursorAfterAPresetWithoutSeparateColors() {
        for dark in [false, true] {
            let (_, session) = makeSession(separate: true)
            session.screenSelectColorPresetNamed("Dark Background")

            reset(session, kColorMapCursor, dark: dark)

            XCTAssertFalse(sessionSeparate(session), "The preset's setting stays until every color is reset")
            assertDisplayed(session, KEY_CURSOR_COLOR, dark: dark,
                            equals: profileColor(KEY_CURSOR_COLOR, separate: true, dark: dark),
                            "The reset cursor shows the profile's color for the appearance of the reset")
        }
    }

    // A color set again after its reset must be reset again before the
    // session puts back the profile's setting.
    func testAColorSetAgainAfterItsResetKeepsThePresetsSettingUntilResetAgain() {
        let (_, session) = makeSession(separate: false)
        session.screenSelectColorPresetNamed("Regular")
        reset(session, kColorMapCursor)
        _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)

        resetAll(session, except: [kColorMapCursor])
        XCTAssertTrue(sessionSeparate(session), "The cursor color set again is not reset yet")
        for dark in [false, true] {
            assertDisplayed(session, KEY_CURSOR_COLOR, dark: dark, equals: escapeColor,
                            "The program's cursor color stays in effect")
        }

        reset(session, kColorMapCursor)
        assertLooksLikeProfile(session, separate: false, "After the last reset")
    }

    // A color a program set before the preset is restored with the others.
    func testAColorSetBeforeThePresetIsRestored() {
        let (_, session) = makeSession(separate: false)
        _ = session.screenSetColor(escapeColor, profileKey: KEY_BACKGROUND_COLOR)
        session.screenSelectColorPresetNamed("Regular")

        resetAll(session)
        assertLooksLikeProfile(session, separate: false, "After every reset")
    }

    // MARK: - Two presets

    func testResettingEverythingAfterTwoPresetsWithSeparateColorsShowsTheProfile() {
        let (_, session) = makeSession(separate: false)
        session.screenSelectColorPresetNamed("Regular")
        session.screenSelectColorPresetNamed("Regular")

        resetAll(session)
        assertLooksLikeProfile(session, separate: false, "After every reset")
    }

    // The second preset puts back the profile's setting, so the resets work
    // as after one preset that keeps the setting: every color a program can
    // reset shows the profile's color.
    func testResettingAfterAPresetThatPutsTheSettingBack() {
        let (_, session) = makeSession(separate: false)
        session.screenSelectColorPresetNamed("Regular")
        session.screenSelectColorPresetNamed("Dark Background")

        resetAll(session)
        XCTAssertFalse(sessionSeparate(session))
        for key in [KEY_FOREGROUND_COLOR, KEY_BACKGROUND_COLOR, KEY_CURSOR_COLOR] {
            for dark in [false, true] {
                assertDisplayed(session, key, dark: dark,
                                equals: profileColor(key, separate: false, dark: dark),
                                "After every reset")
            }
        }
    }

    // The first preset turns separate colors off, so the second one, which
    // has no separate colors either, keeps the session's setting. Only the
    // second writes the link, badge and cursor guide colors, which the
    // profile has only in their Light and Dark variants. Once every color a
    // program can reset has been reset, those colors are the profile's again
    // and the base variants the second preset wrote are gone.
    func testResettingEverythingAfterTwoPresetsWhereOnlyTheSecondWritesColorsTheProfileLacks() {
        let lacking: Set<String> = [KEY_LINK_COLOR, KEY_BADGE_COLOR, KEY_CURSOR_GUIDE_COLOR]
        let (_, session) = makeSession(separate: true, withoutBaseVariant: lacking)
        session.screenSelectColorPresetNamed("Dark Background")
        session.screenSelectColorPresetNamed("Smoooooth")
        XCTAssertFalse(sessionSeparate(session), "The presets turn separate colors off")
        XCTAssertNotNil(session.profile?[KEY_LINK_COLOR], "precondition: the second preset writes the link color")

        resetAll(session)
        assertLooksLikeProfile(session, separate: true, "After every reset")
        for key in lacking {
            XCTAssertNil(session.profile?[key], "The base variant the preset wrote for \(key) is gone")
        }
    }

    // The first preset keeps the profile's separate colors setting and the
    // second turns it off. The resets, made in light mode, put back the
    // Light and Dark variants the first preset wrote, which are not colors
    // the user set, so dark mode shows the profile's dark colors again.
    func testResettingEverythingAfterAPresetThatKeepsTheSettingAndOneThatChangesIt() {
        let (_, session) = makeSession(separate: true)
        session.screenSelectColorPresetNamed("Regular")
        session.screenSelectColorPresetNamed("Dark Background")
        XCTAssertFalse(sessionSeparate(session), "The second preset turns separate colors off")

        resetAll(session)
        assertLooksLikeProfile(session, separate: true, "After every reset")
    }

    // MARK: - The profile edited in Settings meanwhile

    // The user turns separate colors on in the profile while the preset's
    // colors are in effect: the resets give the profile's setting and colors
    // as they are now.
    func testResettingEverythingAfterTurningSeparateColorsOnInSettings() {
        let (guid, session) = makeSession(separate: false)
        session.screenSelectColorPresetNamed("Regular")
        editShared(guid: guid,
                   values: [KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true],
                   session: session)

        resetAll(session)
        XCTAssertTrue(sessionSeparate(session), "The session has the profile's setting as it is now")
        for key in [KEY_FOREGROUND_COLOR, KEY_BACKGROUND_COLOR, KEY_CURSOR_COLOR] {
            for dark in [false, true] {
                assertDisplayed(session, key, dark: dark,
                                equals: profileColor(key, separate: true, dark: dark),
                                "After every reset")
            }
        }
    }

    // The user edits the profile's cursor color while the preset's colors
    // are in effect: the reset shows the edited color.
    func testResettingAfterEditingTheCursorColorInSettings() {
        let (guid, session) = makeSession(separate: false)
        session.screenSelectColorPresetNamed("Regular")
        editShared(guid: guid,
                   values: [KEY_CURSOR_COLOR: ITAddressBookMgr.encode(editedColor) as Any],
                   session: session)

        reset(session, kColorMapCursor)
        for dark in [false, true] {
            assertDisplayed(session, KEY_CURSOR_COLOR, dark: dark, equals: editedColor,
                            "The reset cursor shows the edited color")
        }
        resetAll(session)
        XCTAssertFalse(sessionSeparate(session))
        for dark in [false, true] {
            assertDisplayed(session, KEY_CURSOR_COLOR, dark: dark, equals: editedColor,
                            "After every reset")
        }
    }

    // MARK: - Controls

    // With no preset, a reset gives the profile's color and setting.
    func testResetWithoutAPreset() {
        for separate in [false, true] {
            let (_, session) = makeSession(separate: separate)
            _ = session.screenSetColor(escapeColor, profileKey: KEY_CURSOR_COLOR)
            reset(session, kColorMapCursor)
            XCTAssertEqual(sessionSeparate(session), separate)
            for dark in [false, true] {
                assertDisplayed(session, KEY_CURSOR_COLOR, dark: dark,
                                equals: profileColor(KEY_CURSOR_COLOR, separate: separate, dark: dark),
                                "separate=\(separate)")
            }
        }
    }

    // A preset that keeps the setting: every color a program can reset shows
    // the profile's color after its reset.
    func testResettingAfterAPresetThatKeepsTheSetting() {
        let (_, session) = makeSession(separate: true)
        session.screenSelectColorPresetNamed("Regular")
        XCTAssertTrue(sessionSeparate(session))

        resetAll(session)
        XCTAssertTrue(sessionSeparate(session))
        for key in [KEY_FOREGROUND_COLOR, KEY_BACKGROUND_COLOR, KEY_CURSOR_COLOR] {
            for dark in [false, true] {
                assertDisplayed(session, key, dark: dark,
                                equals: profileColor(key, separate: true, dark: dark),
                                "After every reset")
            }
        }
    }

    // MARK: - Colors set by other escape sequences

    private let tabRed = NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)

    private func storedColor(_ session: PTYSession, _ key: String) -> NSColor? {
        guard let dict = session.profile?[key] as? [AnyHashable: Any] else {
            return nil
        }
        return ITAddressBookMgr.decodeColor(dict)
    }

    // A tab color a program set with OSC 6 belongs to OSC 6, not to the
    // preset, so the resets after a preset leave it alone.
    private func checkProgramTabColorSurvives(setBeforePreset: Bool) {
        let (_, session) = makeSession(separate: false, tabColor: false)
        if setBeforePreset {
            session.screenSetCurrentTabColor(tabRed)
        }
        session.screenSelectColorPresetNamed("Regular")
        if !setBeforePreset {
            session.screenSetCurrentTabColor(tabRed)
        }
        XCTAssertTrue(matches(session.tabColor, tabRed), "precondition: the program's tab color is in effect")

        resetAll(session)

        assertLooksLikeProfile(session, separate: false, "After every reset")
        XCTAssertTrue(matches(session.tabColor, tabRed),
                      "The session still shows the program's tab color, not \(String(describing: session.tabColor))")
        XCTAssertTrue(matches(storedColor(session, KEY_TAB_COLOR), tabRed),
                      "The session's profile keeps the program's tab color")
    }

    func testProgramTabColorSetBeforeThePresetSurvivesTheResets() {
        checkProgramTabColorSurvives(setBeforePreset: true)
    }

    func testProgramTabColorSetAfterThePresetSurvivesTheResets() {
        checkProgramTabColorSurvives(setBeforePreset: false)
    }

    // “Regular” has no underline color. An underline color a program set
    // with its own escape sequence is not the preset's to put back.
    func testColorSetByItsOwnEscapeSequenceThatThePresetDidNotWriteSurvives() {
        let (_, session) = makeSession(separate: false)
        _ = session.screenSetColor(escapeColor, profileKey: KEY_UNDERLINE_COLOR)
        session.screenSelectColorPresetNamed("Regular")

        resetAll(session)

        assertLooksLikeProfile(session, separate: false, except: [KEY_UNDERLINE_COLOR], "After every reset")
        for dark in [false, true] {
            assertDisplayed(session, KEY_UNDERLINE_COLOR, dark: dark, equals: escapeColor,
                            "The program's underline color stays in effect")
        }
    }

    // MARK: - Edits in Edit Session after the preset

    // The user edits the cursor color for this session after the preset,
    // which writes the Light and Dark variants the session draws. The resets
    // must not take that edit away: the cursor shows the edited color after
    // its own reset and still after the profile's setting comes back.
    func testCursorColorEditedAfterThePresetSurvivesTheResets() {
        let (_, session) = makeSession(separate: false)
        session.screenSelectColorPresetNamed("Regular")
        let encoded = ITAddressBookMgr.encode(editedColor) as Any
        session.setSessionSpecificProfileValues([KEY_CURSOR_COLOR + COLORS_LIGHT_MODE_SUFFIX: encoded,
                                                 KEY_CURSOR_COLOR + COLORS_DARK_MODE_SUFFIX: encoded])
        for dark in [false, true] {
            assertDisplayed(session, KEY_CURSOR_COLOR, dark: dark, equals: editedColor,
                            "precondition: the edit is shown")
        }

        reset(session, kColorMapCursor)
        for dark in [false, true] {
            assertDisplayed(session, KEY_CURSOR_COLOR, dark: dark, equals: editedColor,
                            "The cursor's reset keeps the color the user chose for this session")
        }

        resetAll(session)
        assertLooksLikeProfile(session, separate: false, except: [KEY_CURSOR_COLOR], "After every reset")
        for dark in [false, true] {
            assertDisplayed(session, KEY_CURSOR_COLOR, dark: dark, equals: editedColor,
                            "The edit is still shown once the profile's setting is back")
        }
    }

    // MARK: - Custom presets when none exist yet

    // Runs the body with no custom presets in the user defaults, as for a
    // user who has never imported one, and puts the user's presets back
    // afterward.
    private func withNoCustomPresets(_ body: () -> Void) {
        let defaults = iTermUserDefaults.userDefaults()
        let saved = defaults.object(forKey: kCustomColorPresetsKey)
        defer { defaults.set(saved, forKey: kCustomColorPresetsKey) }
        defaults.removeObject(forKey: kCustomColorPresetsKey)
        body()
    }

    // Adding the first custom preset stores exactly that preset, under the
    // name it was given. The user defaults hold no custom presets until the
    // first one is added, so the value read from them is nil, and copying
    // it must not pass nil to a parameter declared nonnull. Passing nil
    // would store the same presets, so only a run with the nullability
    // check (tools/run_tests.expect -nullability) can see that fault.
    func testAddingTheFirstCustomPresetStoresOnlyThatPreset() {
        withNoCustomPresets {
            let colors: [String: Any] = [KEY_FOREGROUND_COLOR: ["Red Component": 0.25,
                                                                "Green Component": 0.5,
                                                                "Blue Component": 0.75,
                                                                "Color Space": "sRGB"]]
            iTermColorPresets.addColorPreset("First Preset", withColors: colors)
            let stored = iTermUserDefaults.userDefaults().dictionary(forKey: kCustomColorPresetsKey)
            XCTAssertEqual(stored as NSDictionary?, ["First Preset": colors] as NSDictionary)
        }
    }

    // Deleting a preset when there are no custom presets stores an empty
    // set of custom presets. Copying the presets, which are nil until the
    // first one is added, must not pass nil to a parameter declared
    // nonnull. Passing nil would store the same empty set, so only a run
    // with the nullability check (tools/run_tests.expect -nullability) can
    // see that fault.
    func testDeletingAPresetWithNoCustomPresetsStoresAnEmptySet() {
        withNoCustomPresets {
            iTermColorPresets.deletePreset(withName: "Missing Preset")
            let stored = iTermUserDefaults.userDefaults().dictionary(forKey: kCustomColorPresetsKey)
            XCTAssertEqual(stored as NSDictionary?, [:] as NSDictionary)
        }
    }
}
