//
//  SettingsClosedPanelUpdateTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

// When the settings window closes, its panes unregister their controls but live on, and some
// still hear about settings that change. Run with -nullability: a pane that passed nil for the
// missing control was reported there.
final class SettingsClosedPanelUpdateTests: XCTestCase {
    private var savedLanguageAgnostic = false

    override func setUp() {
        super.setUp()
        savedLanguageAgnostic = iTermPreferences.bool(forKey: kPreferenceKeyLanguageAgnosticKeyBindings)
    }

    override func tearDown() {
        iTermPreferences.setBool(savedLanguageAgnostic, forKey: kPreferenceKeyLanguageAgnosticKeyBindings)
        super.tearDown()
    }

    func testKeysPaneIgnoresAChangeAfterTheWindowCloses() throws {
        var keys: iTermPreferencesBaseViewController?
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            keys = SettingsPanes.panes(of: panel)?.settings.first {
                NSStringFromClass(type(of: $0)) == "KeysPreferencesViewController"
            }
        }
        let pane = try XCTUnwrap(keys)
        XCTAssertTrue(SettingsPanes.turnRunLoop(until: { SettingsPanes.entries(of: pane).isEmpty }),
                      "precondition: closing the window unregisters the pane's controls")

        // What the input-method offer does from outside Settings.
        iTermPreferences.setBool(!savedLanguageAgnostic, forKey: kPreferenceKeyLanguageAgnosticKeyBindings)
        pane.updateControl(forKey: kPreferenceKeyLanguageAgnosticKeyBindings)

        XCTAssertTrue(SettingsPanes.entries(of: pane).isEmpty)
    }

    // Another settings window (or the rich tabs intro) says it changed a setting the closed
    // window's pane has a control for. The pane used to assert that it still had the control.
    func testAppearancePaneIgnoresAChangeFromAnotherPanelAfterTheWindowCloses() throws {
        var appearance: iTermPreferencesBaseViewController?
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            appearance = SettingsPanes.panes(of: panel)?.settings.first {
                $0 is AppearancePreferencesViewController
            }
        }
        let pane = try XCTUnwrap(appearance)
        XCTAssertTrue(SettingsPanes.turnRunLoop(until: { SettingsPanes.entries(of: pane).isEmpty }),
                      "precondition: closing the window unregisters the pane's controls")

        NotificationCenter.default.post(name: NSNotification.Name(kPreferenceDidChangeFromOtherPanel),
                                        object: nil,
                                        userInfo: [kPreferenceDidChangeFromOtherPanelKeyUserInfoKey: kPreferenceKeyTabPosition])

        XCTAssertTrue(SettingsPanes.entries(of: pane).isEmpty)
    }
}
