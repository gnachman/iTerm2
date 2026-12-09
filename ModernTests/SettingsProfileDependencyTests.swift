//
//  SettingsProfileDependencyTests.swift
//  ModernTests
//
//  In profile panes, a control enabled by another setting (here Progress Bar Height, enabled by
//  Enable Progress Bars) must follow the selected profile. It used to be watched through an
//  observer bound to whichever profile was current when the pane loaded (or none, depending on
//  the order the nib woke its objects), so for any other profile, changing the setting left the
//  dependent control stale, and selecting a profile didn't update it either.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsProfileDependencyTests: XCTestCase {
    private let firstGuid = "SettingsProfileDependencyTests.first"
    private let secondGuid = "SettingsProfileDependencyTests.second"

    func testDependentControlFollowsTheSelectedProfile() throws {
        let model = try XCTUnwrap(ProfileModel(name: "SettingsProfileDependencyTests"))
        model.addBookmark([KEY_GUID: firstGuid, KEY_NAME: "First",
                           KEY_ENABLE_PROGRESS_BARS: true, KEY_SILENCE_BELL: false])
        model.addBookmark([KEY_GUID: secondGuid, KEY_NAME: "Second",
                           KEY_ENABLE_PROGRESS_BARS: false, KEY_SILENCE_BELL: true])
        model.setDefaultByGuid(firstGuid)

        autoreleasepool {
            let panel = PreferencePanel(profileModel: model, editCurrentSessionMode: false)
            guard let contentView = panel.window?.contentView else {
                XCTFail("No window")
                return
            }
            let viewControllers = SettingsPanes.viewControllers(under: contentView)
            guard let profiles = viewControllers.compactMap({ $0 as? ProfilePreferencesViewController }).first,
                  let session = viewControllers.first(where: {
                      String(describing: type(of: $0)) == "ProfilesSessionPreferencesViewController"
                  }),
                  let enable = info(for: KEY_ENABLE_PROGRESS_BARS, in: session)?.control as? NSButton,
                  let heightInfo = info(for: KEY_PROGRESS_BAR_HEIGHT, in: session),
                  let height = heightInfo.control as? NSControl,
                  let stepper = heightInfo.associatedStepper,
                  let terminal = viewControllers.first(where: {
                      String(describing: type(of: $0)) == "ProfilesTerminalPreferencesViewController"
                  }),
                  // The bell sound popup's update block skips the usual update path, so only
                  // reloadProfile's enabled-state update covers it.
                  let bellSound = info(for: KEY_BELL_SOUND, in: terminal)?.control as? NSControl else {
                XCTFail("Couldn't find the controls")
                return
            }

            profiles.selectGuid(firstGuid)
            XCTAssertTrue(height.isEnabled, "First profile has progress bars on")
            XCTAssertTrue(stepper.isEnabled, "The stepper matches its text field")
            XCTAssertTrue(bellSound.isEnabled, "First profile doesn't silence the bell")

            // Selecting a profile updates the dependent control.
            profiles.selectGuid(secondGuid)
            XCTAssertFalse(height.isEnabled, "Second profile has progress bars off")
            XCTAssertFalse(stepper.isEnabled, "The stepper matches its text field")
            XCTAssertFalse(bellSound.isEnabled, "Second profile silences the bell")

            // Changing the setting for a profile other than the first updates it too.
            enable.state = .on
            session.settingChanged(enable)
            XCTAssertTrue(height.isEnabled, "Turning progress bars on enables the height")
            enable.state = .off
            session.settingChanged(enable)
            XCTAssertFalse(height.isEnabled, "Turning progress bars off disables the height")
            XCTAssertFalse(stepper.isEnabled, "The stepper matches its text field")

            profiles.selectGuid(firstGuid)
            XCTAssertTrue(height.isEnabled, "Back to the first profile, which has progress bars on")
            XCTAssertTrue(stepper.isEnabled, "The stepper matches its text field")
            XCTAssertTrue(bellSound.isEnabled, "Back to the first profile, which doesn't silence the bell")
            panel.close()
        }
        SettingsPanes.turnRunLoop(until: { false }, maxTurns: 5)
    }

    /// A setting's PreferenceInfo. (A key can map from more than one control, such as a text
    /// field and its stepper; info.control is the main one.)
    private func info(for key: String, in viewController: iTermPreferencesBaseViewController) -> PreferenceInfo? {
        let keyMap = viewController.keyMap
        for control in keyMap.keyEnumerator().allObjects as [AnyObject] {
            if let info = keyMap.object(forKey: control) as? PreferenceInfo, info.key == key {
                return info
            }
        }
        return nil
    }
}
