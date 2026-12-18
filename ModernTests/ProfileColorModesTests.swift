//
//  ProfileColorModesTests.swift
//  ModernTests
//
//  Turning separate light and dark mode colors on seeds each mode's copy from the shared color;
//  turning them off keeps the copy for the mode being edited.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfileColorModesTests: XCTestCase {
    private static func color(_ red: Double, _ green: Double, _ blue: Double) -> [String: Any] {
        ["Color Space": "sRGB", "Red Component": red, "Green Component": green, "Blue Component": blue,
         "Alpha Component": 1.0]
    }
    private let red = color(1, 0, 0)
    private let green = color(0, 1, 0)
    private let blue = color(0, 0, 1)

    private func same(_ a: Any?, _ b: [String: Any]) -> Bool {
        (a as? NSDictionary)?.isEqual(to: b) ?? false
    }

    func testTurningModesOnSeedsMissingCopiesFromTheSharedValue() {
        let profile: [String: Any] = [KEY_FOREGROUND_COLOR: red,
                                      KEY_BACKGROUND_COLOR + COLORS_DARK_MODE_SUFFIX: blue]
        let values = ProfileColorModes.valuesForTurningModesOn(
            in: profile, keys: [KEY_FOREGROUND_COLOR, KEY_BACKGROUND_COLOR, KEY_USE_THEME_MARK_COLORS])
        XCTAssertTrue(same(values[KEY_FOREGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX], red))
        XCTAssertTrue(same(values[KEY_FOREGROUND_COLOR + COLORS_DARK_MODE_SUFFIX], red))
        // An existing copy is kept; the missing one comes from the shared value (the default).
        XCTAssertNil(values[KEY_BACKGROUND_COLOR + COLORS_DARK_MODE_SUFFIX])
        XCTAssertNotNil(values[KEY_BACKGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX])
        // Settings that apply in both modes get no copies.
        XCTAssertNil(values[KEY_USE_THEME_MARK_COLORS + COLORS_LIGHT_MODE_SUFFIX])
    }

    func testTurningModesOffKeepsTheModeBeingEdited() {
        let profile: [String: Any] = [KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
                                      KEY_FOREGROUND_COLOR: red,
                                      KEY_FOREGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX: green,
                                      KEY_FOREGROUND_COLOR + COLORS_DARK_MODE_SUFFIX: blue]
        let keys = [KEY_FOREGROUND_COLOR, KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE]
        XCTAssertTrue(same(ProfileColorModes.valuesForTurningModesOff(in: profile, keys: keys, dark: false)[KEY_FOREGROUND_COLOR], green))
        let dark = ProfileColorModes.valuesForTurningModesOff(in: profile, keys: keys, dark: true)
        XCTAssertTrue(same(dark[KEY_FOREGROUND_COLOR], blue))
        XCTAssertNil(dark[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE])
    }

    /// In the classic Colors pane, turning modes off keeps the colors edited in a mode rather
    /// than going back to the colors from before modes were turned on.
    func testClassicPaneKeepsTheModesColorsWhenTurningModesOff() throws {
        let model = SettingsTestPanel.makeProfileModel(values: [
            KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE: true,
            KEY_FOREGROUND_COLOR: red,
            // The same in both modes, so it doesn't matter which mode the pane is editing.
            KEY_FOREGROUND_COLOR + COLORS_LIGHT_MODE_SUFFIX: green,
            KEY_FOREGROUND_COLOR + COLORS_DARK_MODE_SUFFIX: green,
        ])
        try SettingsTestPanel.withPanel(profileModel: model) { panel in Result<Void, Error> {
            let panes = try XCTUnwrap(SettingsPanes.panes(of: panel))
            let colors = try XCTUnwrap(panes.settings.first { NSStringFromClass(type(of: $0)) == "ProfilesColorsPreferencesViewController" })
            let checkbox = try XCTUnwrap(SettingsPanes.outlet(named: "useSeparateColorsForLightAndDarkMode", of: colors) as? NSButton)
            XCTAssertEqual(checkbox.state, .on)
            checkbox.performClick(nil)
            let profile = try XCTUnwrap(model.bookmark(withGuid: SettingsTestPanel.profileGuid))
            XCTAssertEqual(profile[KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE] as? Bool, false)
            XCTAssertTrue(same(profile[KEY_FOREGROUND_COLOR], green), "\(String(describing: profile[KEY_FOREGROUND_COLOR]))")
        } }.get()
    }
}
