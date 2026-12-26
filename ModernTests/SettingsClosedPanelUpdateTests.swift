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
    private var savedMaxConcurrent = 0

    override func setUp() {
        super.setUp()
        savedLanguageAgnostic = iTermPreferences.bool(forKey: kPreferenceKeyLanguageAgnosticKeyBindings)
        savedMaxConcurrent = iTermPreferences.integer(forKey: kPreferenceKeyMaximumConcurrentTokenExecutions)
    }

    override func tearDown() {
        iTermPreferences.setBool(savedLanguageAgnostic, forKey: kPreferenceKeyLanguageAgnosticKeyBindings)
        iTermPreferences.setInteger(savedMaxConcurrent, forKey: kPreferenceKeyMaximumConcurrentTokenExecutions)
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

    func testLoadingSecondPanelAfterClosingGeneralPaneDoesNotCrash() throws {
        var general: iTermPreferencesBaseViewController?
        var automaticInfo: PreferenceInfo?
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            let pane = SettingsPanes.panes(of: panel)?.settings.first {
                NSStringFromClass(type(of: $0)) == "GeneralPreferencesViewController"
            }
            general = pane
            automaticInfo = pane.flatMap {
                SettingsPanes.entries(of: $0).first {
                    $0.1.key == kPreferenceKeyMaximumConcurrentTokenExecutionsAutomatic
                }?.1
            }
            XCTAssertNotNil(automaticInfo?.observer,
                            "precondition: the Automatic checkbox has a panel-load observer")
            XCTAssertTrue(pane?.keyHasSyntheticGetter(kPreferenceKeyMaximumConcurrentTokenExecutions) ?? false,
                          "precondition: the slider has a synthetic getter while open")
            XCTAssertTrue(pane?.keyHasSyntheticSetter(kPreferenceKeyMaximumConcurrentTokenExecutions) ?? false,
                          "precondition: the slider has a synthetic setter while open")
        }

        let pane = try XCTUnwrap(general)
        let info = try XCTUnwrap(automaticInfo)
        XCTAssertTrue(SettingsPanes.turnRunLoop(until: { SettingsPanes.entries(of: pane).isEmpty }),
                      "precondition: closing the window unregisters the pane's controls")

        // Keep the closed General pane and its Automatic checkbox PreferenceInfo alive while a
        // second PreferencePanel loads and posts kPreferencePanelDidLoadNotification.
        withExtendedLifetime((pane, info)) {
            SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { _ in }
        }

        XCTAssertNil(info.observer)
        XCTAssertFalse(pane.keyHasSyntheticGetter(kPreferenceKeyMaximumConcurrentTokenExecutions))
        XCTAssertFalse(pane.keyHasSyntheticSetter(kPreferenceKeyMaximumConcurrentTokenExecutions))
        XCTAssertFalse(pane.hasControl(withKey: kPreferenceKeyMaximumConcurrentTokenExecutions))
    }

    func testClosedPaneSyntheticAccessorsReturnSafely() throws {
        iTermPreferences.setInteger(0, forKey: kPreferenceKeyMaximumConcurrentTokenExecutions)
        var general: iTermPreferencesBaseViewController?
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            let pane = SettingsPanes.panes(of: panel)?.settings.first {
                NSStringFromClass(type(of: $0)) == "GeneralPreferencesViewController"
            }
            general = pane
            // An open pane whose PreferenceInfo exists but has no synthetic getter/setter block.
            XCTAssertTrue(pane?.hasControl(withKey: kPreferenceKeyQuitWhenAllWindowsClosed) ?? false)
            XCTAssertFalse(pane?.keyHasSyntheticGetter(kPreferenceKeyQuitWhenAllWindowsClosed) ?? true)
            XCTAssertFalse(pane?.keyHasSyntheticSetter(kPreferenceKeyQuitWhenAllWindowsClosed) ?? true)
            XCTAssertNil(pane?.syntheticObject(forKey: kPreferenceKeyQuitWhenAllWindowsClosed))
            pane?.setSyntheticValue(NSNumber(value: true), forKey: kPreferenceKeyQuitWhenAllWindowsClosed)
        }

        let pane = try XCTUnwrap(general)
        XCTAssertTrue(SettingsPanes.turnRunLoop(until: { SettingsPanes.entries(of: pane).isEmpty }),
                      "precondition: closing the window unregisters the pane's controls")

        XCTAssertNil(pane.syntheticObject(forKey: kPreferenceKeyMaximumConcurrentTokenExecutions))
        pane.setSyntheticValue(NSNumber(value: 2), forKey: kPreferenceKeyMaximumConcurrentTokenExecutions)
        XCTAssertEqual(iTermPreferences.integer(forKey: kPreferenceKeyMaximumConcurrentTokenExecutions), 0)
    }

    func testClosedPaneIgnoresOtherPanelChangeNotification() throws {
        var general: iTermPreferencesBaseViewController?
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            general = SettingsPanes.panes(of: panel)?.settings.first {
                NSStringFromClass(type(of: $0)) == "GeneralPreferencesViewController"
            }
        }
        let pane = try XCTUnwrap(general)
        XCTAssertTrue(SettingsPanes.turnRunLoop(until: { SettingsPanes.entries(of: pane).isEmpty }),
                      "precondition: closing the window unregisters the pane's controls")

        NotificationCenter.default.post(
            name: NSNotification.Name(kPreferenceDidChangeFromOtherPanel),
            object: nil,
            userInfo: [kPreferenceDidChangeFromOtherPanelKeyUserInfoKey: kPreferenceKeyQuitWhenAllWindowsClosed])

        XCTAssertFalse(pane.hasControl(withKey: kPreferenceKeyQuitWhenAllWindowsClosed))
        XCTAssertTrue(SettingsPanes.entries(of: pane).isEmpty)
    }
}
