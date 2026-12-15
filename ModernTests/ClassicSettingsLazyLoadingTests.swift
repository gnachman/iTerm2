//
//  ClassicSettingsLazyLoadingTests.swift
//  ModernTests
//
//  Parts of the classic Settings window that are loaded only when they're needed.
//

import XCTest
@testable import iTerm2SharedARC

final class ClassicSettingsLazyLoadingTests: XCTestCase {
    /// Selecting a profile (as opening the window does) doesn't make the smart selection window,
    /// whose nib is loaded when it's first opened.
    func testSmartSelectionWindowIsMadeOnFirstUse() throws {
        let made = SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel -> Bool? in
            // Not visible to Swift, so found by name.
            guard let contentView = panel.window?.contentView,
                  let advancedClass = NSClassFromString("ProfilesAdvancedPreferencesViewController"),
                  let advanced = SettingsPanes.viewControllers(under: contentView)
                    .first(where: { type(of: $0) == advancedClass }),
                  let ivar = class_getInstanceVariable(advancedClass, "_smartSelectionWindowController") else {
                return nil
            }
            return object_getIvar(advanced, ivar) != nil
        }
        XCTAssertEqual(try XCTUnwrap(made, "No Advanced pane"), false)
    }
}
