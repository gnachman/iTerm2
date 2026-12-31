//
//  SettingsClosedPanelSyntheticValueTests.swift
//  ModernTests
//

import XCTest
@testable import iTerm2SharedARC

// When a settings window closes, each pane unregisters its controls on the next turn of the main
// queue, but a pane and the PreferenceInfo objects of its controls can outlive that while
// something still holds them. A pane whose controls compute their values (a synthetic getter and
// setter) must then neither read nor write through a control it no longer has. Each test here
// holds the General pane and its Automatic checkbox's info past the close, which stands in for
// whatever else keeps them alive.
final class SettingsClosedPanelSyntheticValueTests: XCTestCase {
    private let sliderKey = kPreferenceKeyMaximumConcurrentTokenExecutions
    private let automaticKey = kPreferenceKeyMaximumConcurrentTokenExecutionsAutomatic
    private var savedCapacity: Any?

    override func setUp() {
        super.setUp()
        savedCapacity = iTermUserDefaults.userDefaults().object(forKey: sliderKey)
    }

    override func tearDown() {
        if let savedCapacity {
            iTermUserDefaults.userDefaults().set(savedCapacity, forKey: sliderKey)
        } else {
            iTermUserDefaults.userDefaults().removeObject(forKey: sliderKey)
        }
        super.tearDown()
    }

    /// Loads and closes a Settings window, and returns its General pane and the info of the
    /// pane's Automatic checkbox once the pane has unregistered its controls.
    private func closedGeneralPane() throws -> (pane: iTermPreferencesBaseViewController, automatic: PreferenceInfo) {
        var general: iTermPreferencesBaseViewController?
        var automatic: PreferenceInfo?
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            general = SettingsPanes.panes(of: panel)?.settings.first {
                NSStringFromClass(type(of: $0)) == "GeneralPreferencesViewController"
            }
            if let general {
                automatic = SettingsPanes.entries(of: general).first { $0.1.key == automaticKey }?.1
            }
        }
        let pane = try XCTUnwrap(general, "The window should have a General pane")
        let info = try XCTUnwrap(automatic, "The General pane should have the Automatic checkbox")
        XCTAssertTrue(pane.keyHasSyntheticGetter(automaticKey),
                      "precondition: the Automatic checkbox computes its value")
        XCTAssertTrue(pane.keyHasSyntheticSetter(automaticKey),
                      "precondition: the Automatic checkbox computes what it saves")
        XCTAssertTrue(SettingsPanes.turnRunLoop(until: { SettingsPanes.entries(of: pane).isEmpty }),
                      "precondition: closing the window unregisters the pane's controls")
        return (pane, info)
    }

    // Loading any settings window runs the observer of every live PreferenceInfo that has one.
    // The Automatic checkbox's observer updates the capacity slider, whose value comes from a
    // synthetic getter that the closed pane can no longer find, and calling it crashed.
    func testAnotherWindowLoadingAfterTheCloseDoesNotReadAMissingControl() throws {
        let (pane, automatic) = try closedGeneralPane()
        XCTAssertNotNil(automatic.observer, "precondition: the checkbox observes window loads")

        NotificationCenter.default.post(name: .preferencePanelDidLoad, object: nil)

        XCTAssertTrue(SettingsPanes.entries(of: pane).isEmpty)
    }

    // A closed pane has no value to compute for a control it no longer has.
    func testReadingASyntheticValueAfterTheCloseGivesNoValue() throws {
        let (pane, _) = try closedGeneralPane()

        XCTAssertNil(pane.syntheticObject(forKey: automaticKey))
        XCTAssertFalse(pane.bool(forKey: automaticKey))
        XCTAssertEqual(pane.float(forKey: sliderKey), 0)
    }

    // A closed pane saves nothing for a control it no longer has.
    func testWritingASyntheticValueAfterTheCloseSavesNothing() throws {
        let (pane, _) = try closedGeneralPane()
        iTermPreferences.setInteger(0, forKey: sliderKey)

        pane.setBool(false, forKey: automaticKey)
        pane.setFloat(2, forKey: sliderKey)

        XCTAssertEqual(iTermPreferences.integer(forKey: sliderKey), 0)
    }
}
