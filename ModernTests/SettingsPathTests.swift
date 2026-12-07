//
//  SettingsPathTests.swift
//  ModernTests
//
//  Paths to settings as text for the user, in both Settings windows.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsPathTests: XCTestCase {
    func testNewWindowSettingPath() {
        XCTAssertEqual(SettingsPath.string(for: .setting(kPreferenceKeyUseMetal), in: .new),
                       "Settings › General › Performance › GPU rendering")
    }

    func testNewWindowRowLabelLosesItsColon() {
        XCTAssertEqual(SettingsPath.string(for: .setting(KEY_LOGGING_STYLE), in: .new),
                       "Settings › Profiles › Logs › Log format")
    }

    func testNewWindowPagePath() {
        XCTAssertEqual(SettingsPath.string(for: .page(ProfilesCursorPage.identifier), in: .new),
                       "Settings › Profiles › Cursor")
        XCTAssertEqual(SettingsPath.string(for: .page(AIPromptsPage.identifier), in: .new),
                       "Settings › AI › Prompts")
    }

    func testNewWindowControlPath() {
        XCTAssertEqual(SettingsPath.string(for: .control("general.ai.manageModels"), in: .new),
                       "Settings › AI › General › Manage AI Models…")
    }

    func testUnknownLocationIsJustSettings() {
        XCTAssertEqual(SettingsPath.string(for: .setting("NoSuchSetting"), in: .new), "Settings")
    }

    /// The classic window's names: its pane, tabs and the control's name in its search index.
    func testClassicPaths() {
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            XCTAssertEqual(SettingsPath.components(for: .setting(kPreferenceKeyUseMetal), in: .classic(panel))?.prefix(2),
                           ["General", "Magic"])
            // A page with no classic counterpart of its own: where its settings are.
            XCTAssertEqual(SettingsPath.components(for: .page(ProfilesLogsPage.identifier), in: .classic(panel)),
                           ["Profiles", "Session"])
            // Not anywhere: nothing, and string(for:) says just “Settings”.
            XCTAssertNil(SettingsPath.components(for: .setting("NoSuchSetting"), in: .classic(panel)))
        }
    }
}
