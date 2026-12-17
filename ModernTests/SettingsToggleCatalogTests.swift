//
//  SettingsToggleCatalogTests.swift
//  ModernTests
//
//  The checkboxes actions may turn on and off (SettingsToggleCatalog: the Toggle Setting key
//  action's picker and the Set Profile Setting trigger's) come from the new Settings window's
//  pages, and are the ones the classic window offered.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsToggleCatalogTests: XCTestCase {
    private struct Toggle: Hashable, CustomStringConvertible {
        var key: String
        var isProfile: Bool

        var description: String {
            "\(isProfile ? "profile" : "global") \(key)"
        }
    }

    /// The classic window's offerings, as SettingPopupView and ProfileBoolSettingCatalog made
    /// them from its controls.
    /// The classic window's offerings, and whether each checkbox was inverted.
    private static func classicToggles() -> [Toggle: Bool] {
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            var result = [Toggle: Bool]()
            for setting in panel.allSettings() {
                guard setting.info.type == .checkbox || setting.info.type == .invertedCheckbox,
                      let key = setting.info.key,
                      let button = setting.info.control as? NSButton,
                      !button.hiddenFromActions else {
                    continue
                }
                result[Toggle(key: key, isProfile: setting.isProfile)] = setting.info.type == .invertedCheckbox
            }
            return result
        }
    }

    /// Classic offerings the new window rightly doesn't have, and why.
    private static let notOffered: [String: String] = [
        "PhonyOpenTmuxWindowsAsTabsInAttachingWindow": "Not a stored setting, so toggling it did nothing (toggleSetting: needs a default value)",
        "ProfilesSessionPreferencesViewControllerPhonyShortLivedSessionsKey": "Not a stored setting, so toggling it did nothing (toggleProfileSetting: needs a default value)",
        "OpenArrangementAtStartup": "Part of a menu in the new window (Window restoration policy), not a checkbox",
        "Unicode Version": "A number (the version), shown in the new window as a checkbox with a value of its own",
    ]

    /// New offerings the classic window didn't have, and why.
    private static let newlyOffered: [String: String] = [
        "disableMetalInLowPowerMode": "In the classic window's Advanced GPU sheet, which its list left out; it can toggle them",
        "disableMetalWhenUnplugged": "In the classic window's Advanced GPU sheet, which its list left out; it can toggle them",
        "preferIntegratedGPU": "In the classic window's Advanced GPU sheet, which its list left out; it can toggle them",
        "Send Alerts To Companion": "In the classic window's Filter Alerts popover, which its list left out; it can toggle them",
        "Send Bell Alert": "In the classic window's Filter Alerts popover, which its list left out; it can toggle them",
        "Send Idle Alert": "In the classic window's Filter Alerts popover, which its list left out; it can toggle them",
        "Send New Output Alert": "In the classic window's Filter Alerts popover, which its list left out; it can toggle them",
        "Send Session Ended Alert": "In the classic window's Filter Alerts popover, which its list left out; it can toggle them",
        "Send Terminal Generated Alerts": "In the classic window's Filter Alerts popover, which its list left out; it can toggle them",
        "Suppress Alerts in Active Session": "In the classic window's Filter Alerts popover, which its list left out; it can toggle them",
        "NaturalWidthComplexScripts": "Experimental, and offered only in the new window; the classic window has it in neither its Experimental tab nor Advanced",
    ]

    /// Checkboxes the new window says the other way around, and why.
    private static let newlyInverted: [String: String] = [
        "Disable Printing": "Said positively: “Sessions may initiate printing” (the trigger offers it as stored, with its uninverted name)",
        "Disable Smcup Rmcup": "Said positively: “Sessions may save and restore the alternate screen” (the trigger offers it as stored, with its uninverted name)",
    ]

    func testOffersTheClassicWindowsCheckboxes() {
        let classic = Self.classicToggles()
        XCTAssertGreaterThan(classic.count, 50)
        var new = [Toggle: Bool]()
        for entry in SettingsToggleCatalog.entries() {
            new[Toggle(key: entry.key, isProfile: entry.isProfile)] = entry.inverted
        }
        let missing = Set(classic.keys).subtracting(new.keys).filter { Self.notOffered[$0.key] == nil }
        let extra = Set(new.keys).subtracting(classic.keys).filter { Self.newlyOffered[$0.key] == nil }
        let inverted = Set(classic.keys).intersection(new.keys).filter {
            classic[$0] != new[$0] && Self.newlyInverted[$0.key] == nil
        }
        XCTAssertEqual(missing.map(\.description).sorted(), [], "Offered by the classic window only")
        XCTAssertEqual(extra.map(\.description).sorted(), [], "Offered by the new window only")
        XCTAssertEqual(inverted.map(\.description).sorted(), [], "Inverted in one window only")
    }

    /// Each setting is offered once, named, with where it is.
    func testEntriesAreNamedAndPlaced() {
        let entries = SettingsToggleCatalog.entries()
        let settings = entries.map { "\($0.isProfile) \($0.key)" }
        XCTAssertEqual(settings.count, Set(settings).count)
        for entry in entries {
            XCTAssertFalse(entry.label.isEmpty, entry.key)
            XCTAssertFalse(entry.pathComponents.isEmpty, entry.key)
        }
        // The two “Apps can change this” checkboxes say which option key.
        let left = entries.first { $0.key == KEY_LEFT_OPTION_KEY_CHANGEABLE }
        let right = entries.first { $0.key == KEY_RIGHT_OPTION_KEY_CHANGEABLE }
        XCTAssertNotNil(left)
        XCTAssertNotNil(right)
        XCTAssertNotEqual(left?.label, right?.label)
    }

    /// An entry said to store a Bool has a Bool default, so a trigger storing On or Off doesn't
    /// write a Bool over a number.
    func testStoresBoolMeansTheDefaultIsABool() {
        for entry in SettingsToggleCatalog.entries() where entry.storesBool && entry.key != kPreferenceKeyAddBonjourHostsToProfiles {
            let value: Any? = entry.isProfile
                ? iTermProfilePreferences.defaultObject(forKey: entry.key)
                : iTermPreferences.defaultObject(forKey: entry.key)
            guard let value else {
                continue
            }
            XCTAssertEqual(CFGetTypeID(value as CFTypeRef), CFBooleanGetTypeID(), "\(entry.isProfile ? "profile" : "global") \(entry.key)")
        }
    }

    /// The Set Profile Setting trigger offers profile checkboxes other than title reporting; an
    /// inverted one only under its name said the way its setting is stored, since the trigger
    /// stores On as true.
    func testTriggerCatalog() {
        let entries = ProfileBoolSettingCatalog.entries()
        XCTAssertTrue(entries.contains { $0.key == "Prevent Sleep" })
        XCTAssertFalse(entries.contains { $0.key == KEY_ALLOW_TITLE_REPORTING })
        let inverted = SettingsToggleCatalog.entries().filter(\.inverted)
        XCTAssertFalse(inverted.isEmpty)
        for entry in inverted {
            let offered = entries.first { $0.key == entry.key }
            XCTAssertEqual(offered?.label, entry.uninvertedLabel, entry.key)
        }
        // As the classic window offered them, plain.
        XCTAssertEqual(entries.first { $0.key == KEY_DISABLE_PRINTING }?.label, "Disable session-initiated printing")
        XCTAssertEqual(entries.first { $0.key == KEY_DISABLE_SMCUP_RMCUP }?.label, "Disable save/restore alternate screen")
        XCTAssertEqual(entries.map(\.label), entries.map(\.label).sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
        let global = Set(SettingsToggleCatalog.entries().filter { !$0.isProfile }.map(\.key))
        XCTAssertTrue(entries.allSatisfy { !global.contains($0.key) })
    }

    /// A Toggle Setting action made when its setting had another name (as in the classic window)
    /// still shows its setting in the picker.
    func testPickerSelectsAnActionMadeUnderAnotherName() throws {
        let entry = try XCTUnwrap(SettingsToggleCatalog.entries().first { $0.key == "Prevent Sleep" })
        let old = iTermKeyBindingAction.toggleSettingParameter(forKey: entry.key, isProfile: true, label: "An old name")
        let popup = SettingPopupView()
        XCTAssertTrue(popup.select(identifier: old))
        XCTAssertEqual(popup.selectedTitle, entry.label)
        let selected = try XCTUnwrap(popup.selectedIdentifier)
        let dict = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(selected.utf8)) as? [String: Any])
        XCTAssertEqual(dict["key"] as? String, entry.key)
        XCTAssertEqual((dict["isProfile"] as? NSNumber)?.boolValue, true)
        // Another setting with the same key isn't it.
        XCTAssertFalse(popup.select(identifier: iTermKeyBindingAction.toggleSettingParameter(forKey: entry.key,
                                                                                               isProfile: false,
                                                                                               label: entry.label)))
    }

    /// A Toggle Setting action whose setting the picker doesn't offer (as the classic window
    /// did) keeps it when the binding is edited, until another setting is chosen or the action
    /// changes.
    func testPickerKeepsASettingItDoesNotOffer() throws {
        let old = iTermKeyBindingAction.toggleSettingParameter(forKey: "OpenArrangementAtStartup",
                                                              isProfile: false,
                                                              label: "Open Default Window Arrangement")
        XCTAssertFalse(SettingsToggleCatalog.entries().contains { $0.key == "OpenArrangementAtStartup" })
        let popup = SettingPopupView()
        XCTAssertFalse(popup.select(identifier: old))
        XCTAssertEqual(popup.selectedIdentifier, old)
        popup.reloadData()
        XCTAssertEqual(popup.selectedIdentifier, old)
        // Choosing a setting replaces it.
        let entry = try XCTUnwrap(SettingsToggleCatalog.entries().first { $0.key == "Prevent Sleep" })
        let chosen = iTermKeyBindingAction.toggleSettingParameter(forKey: entry.key, isProfile: true, label: entry.label)
        XCTAssertTrue(popup.select(identifier: chosen))
        XCTAssertEqual(popup.selectedIdentifier, chosen)
        // So does another action.
        let other = SettingPopupView()
        other.select(identifier: old)
        other.forgetUnofferedSetting()
        XCTAssertNil(other.selectedIdentifier)
    }

    /// None of this loads or reads the classic window.
    func testDoesNotUseTheClassicWindow() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("sources")
        for path in ["Settings/Window/SettingsToggleCatalog.swift",
                     "Settings/SettingPopupView.swift",
                     "Triggers/ProfileBoolSettingCatalog.swift"] {
            let text = try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
            XCTAssertFalse(text.contains("PreferencePanel"), path)
            XCTAssertFalse(text.contains("allSettings"), path)
        }
    }
}
