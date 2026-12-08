//
//  SettingsRouterRevealTests.swift
//  ModernTests
//
//  Where links to a setting from elsewhere in the app (SettingsRouter.revealSetting) go with the
//  new Settings window in use: to its control there, falling back to the classic window only for
//  a setting the new window doesn't have.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsRouterRevealTests: XCTestCase {
    /// The settings the app links to (callers of revealSettingWithKey:) have controls in the new
    /// window, so those links don't open the classic window.
    func testLinkedSettingsAreInTheNewWindow() {
        let keys = [kPreferenceKeyLoadPrefsFromCustomFolder,
                    kPreferenceKeyTmuxPauseModeAgeLimit,
                    kPreferenceKeyAllowClipboardAccessFromTerminal,
                    kPreferenceKeyReportHorizontalScrollEvents,
                    kPreferenceKeyActions,
                    kPreferenceKeySnippets,
                    KEY_AUTOLOG,
                    kPreferenceKeyClickToSelectCommand,
                    kPreferenceKeyAPIAuthentication,
                    kPreferenceKeyEnableAI]
        let missing = keys.filter { SettingsWindowController.place(forKey: $0, in: SettingsNavigation.tree) == nil }
        XCTAssertEqual(missing, [])
    }

    /// A control's place names it, to highlight; a page that edits a setting as a whole doesn't.
    func testPlaces() throws {
        let clipboard = try XCTUnwrap(SettingsWindowController.place(forKey: kPreferenceKeyAllowClipboardAccessFromTerminal,
                                                                     in: SettingsNavigation.tree))
        XCTAssertNotNil(clipboard.nodeIdentifier)
        let enableAI = try XCTUnwrap(SettingsWindowController.place(forKey: kPreferenceKeyEnableAI, in: SettingsNavigation.tree))
        XCTAssertEqual(enableAI.nodeIdentifier, kPreferenceKeyEnableAI)
        let actions = try XCTUnwrap(SettingsWindowController.place(forKey: kPreferenceKeyActions, in: SettingsNavigation.tree))
        XCTAssertEqual(actions.identifierPath.last, ActionsPage.identifier)
        XCTAssertNil(actions.nodeIdentifier)
    }

    func testScopeOfAFoundSetting() {
        XCTAssertEqual(SettingsWindowController.place(forKey: KEY_AUTOLOG, in: SettingsNavigation.tree)?.scope, .profile)
        XCTAssertEqual(SettingsWindowController.place(forKey: kPreferenceKeyAllowClipboardAccessFromTerminal,
                                                        in: SettingsNavigation.tree)?.scope, .global)
        XCTAssertNil(SettingsWindowController.place(forKey: "NoSuchSetting", in: SettingsNavigation.tree))
    }

    /// Edit Session's pages have only profile settings.
    func testEditSessionHasOnlyProfileSettings() {
        XCTAssertNotNil(SettingsWindowController.place(forKey: KEY_AUTOLOG, in: SettingsNavigation.editSessionTree))
        XCTAssertNil(SettingsWindowController.place(forKey: kPreferenceKeyAllowClipboardAccessFromTerminal,
                                                      in: SettingsNavigation.editSessionTree))
    }
}
