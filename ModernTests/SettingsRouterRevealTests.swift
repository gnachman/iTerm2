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
    /// The settings the app links to (callers of revealSettingWithKey: and the like), by the
    /// constants their callers name. Each is checked against the sources below, so a new link
    /// must be listed here, where it's checked against the new window.
    private static let linkedGlobalSettings: [String: String] = [
        "kPreferenceKeyLoadPrefsFromCustomFolder": kPreferenceKeyLoadPrefsFromCustomFolder,
        "kPreferenceKeyTmuxPauseModeAgeLimit": kPreferenceKeyTmuxPauseModeAgeLimit,
        "kPreferenceKeyAllowClipboardAccessFromTerminal": kPreferenceKeyAllowClipboardAccessFromTerminal,
        "kPreferenceKeyReportHorizontalScrollEvents": kPreferenceKeyReportHorizontalScrollEvents,
        "kPreferenceKeyActions": kPreferenceKeyActions,
        "kPreferenceKeySnippets": kPreferenceKeySnippets,
        "kPreferenceKeyClickToSelectCommand": kPreferenceKeyClickToSelectCommand,
        "kPreferenceKeyAPIAuthentication": kPreferenceKeyAPIAuthentication,
        "kPreferenceKeyEnableAI": kPreferenceKeyEnableAI,
        "kPhonyPreferenceKeyInstallAIPlugin": kPhonyPreferenceKeyInstallAIPlugin,
    ]

    /// Profile settings the app links to, which may be shown in Settings or in Edit Session.
    private static let linkedProfileSettings: [String: String] = [
        "KEY_AUTOLOG": KEY_AUTOLOG,
        "KEY_TMUX_NEWLINE": KEY_TMUX_NEWLINE,
        "KEY_DISABLE_WINDOW_RESIZING": KEY_DISABLE_WINDOW_RESIZING,
        "KEY_DISABLE_UNFOCUSED_WINDOW_RESIZING": KEY_DISABLE_UNFOCUSED_WINDOW_RESIZING,
    ]

    /// Profile settings the app links to only in Settings, whose pages Edit Session leaves out
    /// (Windows & Tabs is about the window, not the session).
    private static let linkedSettingsOnlyProfileSettings: [String: String] = [
        "KEY_SHOW_RICH_TAB_CONTENT": KEY_SHOW_RICH_TAB_CONTENT,
    ]

    /// The settings the app links to have controls in the new window, so those links don't open
    /// the classic window.
    func testLinkedSettingsAreInTheNewWindow() {
        var missing = [String]()
        for (name, key) in Self.linkedGlobalSettings.sorted(by: { $0.key < $1.key })
        where SettingsWindowController.place(forKey: key, in: SettingsNavigation.tree) == nil {
            missing.append("Settings: \(name)")
        }
        for (name, key) in Self.linkedSettingsOnlyProfileSettings.sorted(by: { $0.key < $1.key })
        where SettingsWindowController.place(forKey: key, in: SettingsNavigation.tree) == nil {
            missing.append("Settings: \(name)")
        }
        for (name, key) in Self.linkedProfileSettings.sorted(by: { $0.key < $1.key }) {
            if SettingsWindowController.place(forKey: key, in: SettingsNavigation.tree) == nil {
                missing.append("Settings: \(name)")
            }
            if SettingsWindowController.place(forKey: key, in: SettingsNavigation.editSessionTree) == nil {
                missing.append("Edit Session: \(name)")
            }
        }
        XCTAssertEqual(missing, [])
    }

    /// Every setting the sources link to is listed above.
    func testEveryLinkedSettingIsListed() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("sources")
        // The key is the first argument (an Objective-C selector's or Swift's key: label), named
        // by a constant. That leaves out a method passing its own parameter along and the
        // selectors in @objc(...).
        let regex = try NSRegularExpression(pattern: #"(revealSettingWithKey:|revealProfileSettingWithKey:|revealSetting\(key:)\s*((k[A-Z]|KEY_)\w*)"#)
        let listed = Set(Self.linkedGlobalSettings.keys)
            .union(Self.linkedProfileSettings.keys)
            .union(Self.linkedSettingsOnlyProfileSettings.keys)
        var found = Set<String>()
        var unlisted = [String]()
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator {
            guard ["m", "mm", "swift"].contains(url.pathExtension),
                  let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else {
                continue
            }
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let nameRange = Range(match.range(at: 2), in: text) else {
                    continue
                }
                let name = String(text[nameRange])
                found.insert(name)
                if !listed.contains(name) {
                    unlisted.append("\(url.lastPathComponent): \(name)")
                }
            }
        }
        XCTAssertEqual(unlisted.sorted(), [], "Add these to linkedGlobalSettings, linkedProfileSettings or linkedSettingsOnlyProfileSettings")
        // The pattern still finds the links.
        XCTAssertTrue(found.contains("kPhonyPreferenceKeyInstallAIPlugin"))
        XCTAssertTrue(found.contains("KEY_TMUX_NEWLINE"))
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
        // A custom view named for the setting.
        let plugin = try XCTUnwrap(SettingsWindowController.place(forKey: kPhonyPreferenceKeyInstallAIPlugin,
                                                                  in: SettingsNavigation.tree))
        XCTAssertEqual(plugin.identifierPath.last, AIGeneralPage.identifier)
        XCTAssertEqual(plugin.nodeIdentifier, kPhonyPreferenceKeyInstallAIPlugin)
    }

    func testScopeOfAFoundSetting() {
        XCTAssertEqual(SettingsWindowController.place(forKey: KEY_AUTOLOG, in: SettingsNavigation.tree)?.scope, .profile)
        XCTAssertEqual(SettingsWindowController.place(forKey: kPreferenceKeyAllowClipboardAccessFromTerminal,
                                                        in: SettingsNavigation.tree)?.scope, .global)
        XCTAssertNil(SettingsWindowController.place(forKey: "NoSuchSetting", in: SettingsNavigation.tree))
    }

    /// Revealing a profile setting in a profile chooses it and highlights the setting.
    func testRevealInAProfile() throws {
        let model = SettingsTestPanel.makeProfileModel()
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other"])
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false, profileModel: model)
        defer {
            controller.close()
        }
        XCTAssertTrue(controller.reveal(settingKey: KEY_AUTOLOG, profileGuid: "other"))
        XCTAssertEqual(controller.profileGuid, "other")
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        XCTAssertNotNil(page.highlightedRow)
    }

    /// Revealing a setting in a profile that's gone (as a session's, deleted since it started)
    /// shows the page without choosing another profile (the default) and highlighting the
    /// setting there, which would say it's the profile meant.
    func testRevealInAMissingProfileLeavesTheSelectionAlone() throws {
        let model = SettingsTestPanel.makeProfileModel()
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other"])
        let controller = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false, profileModel: model)
        defer {
            controller.close()
        }
        controller.selectProfile(guid: "other")
        XCTAssertTrue(controller.reveal(settingKey: KEY_AUTOLOG, profileGuid: "missing"))
        XCTAssertEqual(controller.profileGuid, "other")
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        XCTAssertEqual(page.highlightedRow, nil)
    }

    /// “Use Classic Settings” from a page whose settings the classic window can't find by key goes
    /// to the page's own place there: Automatic Switching's rules are a table in Profiles ›
    /// Advanced.
    func testClassicLocationOfAutomaticSwitching() {
        XCTAssertEqual(SettingsRouter.classicLocation(of: ProfilesAutomaticSwitchingPage.self,
                                                      profileGuid: "g",
                                                      classicSettings: []),
                       .inProfile("g", .setting("NoUserDefaultAutomaticProfileSwitching")))
        XCTAssertNil(SettingsRouter.classicLocation(of: ProfilesAutomaticSwitchingPage.self,
                                                    profileGuid: nil,
                                                    classicSettings: []))
    }

    /// Every page that names its place in the classic window names one the classic window's
    /// search index has (added there with addViewToSearchIndex:…key:). Smart Selection and
    /// Semantic History, whose settings are search-only there too, name theirs.
    func testClassicSearchKeysAreInTheClassicSearchIndex() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("sources/Settings")
        var indexed = Set<String>()
        let regex = try NSRegularExpression(pattern: #"addViewToSearchIndex:[^;]*?key:\s*@"(\w+)""#)
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        for case let url as URL in enumerator where url.pathExtension == "m" {
            guard let text = try? String(contentsOf: url, encoding: .utf8) else {
                continue
            }
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range(at: 1), in: text) {
                    indexed.insert(String(text[range]))
                }
            }
        }
        let pages = SettingsNavigation.tree.flatMap(\.pages).map(\.page)
        let named = pages.compactMap { page in page.classicSearchKey.map { (page.identifier, $0) } }
        for (identifier, key) in named {
            XCTAssertTrue(indexed.contains(key), "\(identifier): \(key)")
        }
        XCTAssertEqual(Set(named.map(\.0)), [ProfilesAutomaticSwitchingPage.identifier,
                                              ProfilesSmartSelectionPage.identifier,
                                              ProfilesSemanticHistoryPage.identifier])
    }

    /// Otherwise it goes to the first of the page's settings that the classic window has.
    func testClassicLocationOfAPageWithClassicSettings() throws {
        let edited = ProfilesTriggersPage().define().editedSettings.map(\.name)
        let first = try XCTUnwrap(edited.first)
        XCTAssertEqual(SettingsRouter.classicLocation(of: ProfilesTriggersPage.self,
                                                      profileGuid: "g",
                                                      classicSettings: Set(edited)),
                       .inProfile("g", .setting(first)))
        XCTAssertNil(SettingsRouter.classicLocation(of: ProfilesTriggersPage.self,
                                                    profileGuid: "g",
                                                    classicSettings: []))
    }

    /// Edit Session's pages have only profile settings.
    func testEditSessionHasOnlyProfileSettings() {
        XCTAssertNotNil(SettingsWindowController.place(forKey: KEY_AUTOLOG, in: SettingsNavigation.editSessionTree))
        XCTAssertNil(SettingsWindowController.place(forKey: kPreferenceKeyAllowClipboardAccessFromTerminal,
                                                      in: SettingsNavigation.editSessionTree))
    }
}
