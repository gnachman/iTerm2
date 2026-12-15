//
//  SettingsParityTests.swift
//  ModernTests
//
//  The new Settings window against the classic one: every setting a classic control edits has a
//  place in the new window, and where both have a control for a setting, the two are enabled
//  and shown under the same conditions. Conditions are compared by changing one setting at a
//  time (each checkbox and each pop-up item of the classic pane the control is in) and looking
//  at both windows' controls.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsParityTests: XCTestCase {
    /// A control in the classic window.
    private struct ClassicControl {
        var setting: SettingReference
        var info: PreferenceInfo
        var pane: iTermPreferencesBaseViewController
    }

    /// Classic settings the new window has no control for, and why.
    private static let notInNewWindow: [String: String] = [
        "EnableRendezvous": "In the Profiles list's actions menu (SettingsProfileList), since what it does is add profiles.",
        "NoUserDefaultAIPromptPlaceholder": "Not a setting: the classic AI prompt text view's. The new window's prompt editor is a custom view (AIPromptsPage).",
    ]

    /// Classic controls (by key, often a phony one) and the new window's synthetic control that
    /// does their job under another name.
    private static let renamed: [String: String] = [
        "OpenArrangementAtStartup": "general.startup.policy",
        "PhonyAllowSendingClipboardContents": "general.selection.sendClipboard",
        "PhonyOpenTmuxWindowsAsTabsInAttachingWindow": "general.tmux.tabsInAttachingWindow",
        "PhonyOpenUnrecognizedTmuxWindowsIn": "general.tmux.unrecognizedWindows",
        "Profile Type (Phony)": "general.profileType",
        "ProfilesSessionPreferencesViewControllerPhonyShortLivedSessionsKey": "session.warnAboutShortLivedSessions",
    ]

    /// Differences in when a control is enabled or shown that are intended, by setting and
    /// “enabled” or “visible”, and why.
    private static let intendedDifferences: [String: String] = [
        "Has Hotkey visible": "The classic window shows it (in an iTermSharedProfileEnclosure) only once the window is shown, which the test's isn't.",
        "Background Image Folder Interval visible": "The rotation interval shows only for a folder of images.",
        "Background Image Mode enabled": "Scaling means nothing until an image is chosen.",
        "Background Image Source Mode enabled": "Never disabled: what Use background image means depends on it.",
        "UseCustomScriptsFolder enabled": "Disabled with the rest of the Python API page while the API is off.",
        "Blend enabled": "Blending means nothing until an image is chosen.",
        "Cursor Guide Color enabled": "A refinement of the cursor guide checkbox.",
        "PreserveWindowSizeWhenTabBarVisibilityChanges enabled": "The classic window updates it only when its Hide Tab checkbox is clicked; the new window follows the setting.",
        "Send Bell Alert enabled": "Filter Alerts is a refinement of Notification Center alerts.",
        "Send Idle Alert enabled": "Filter Alerts is a refinement of Notification Center alerts.",
        "Send New Output Alert enabled": "Filter Alerts is a refinement of Notification Center alerts.",
        "Send Session Ended Alert enabled": "Filter Alerts is a refinement of Notification Center alerts.",
        "Send Terminal Generated Alerts enabled": "Filter Alerts is a refinement of Notification Center alerts.",
        "Suppress Alerts in Active Session enabled": "Filter Alerts is a refinement of Notification Center alerts.",
        "Working Directory visible": "The path field shows only when the directory is a custom one.",
        "disableMetalInLowPowerMode enabled": "A refinement of GPU rendering.",
        "disableMetalWhenUnplugged enabled": "A refinement of GPU rendering.",
    ]

    /// More, for a browser profile: the classic window shows these for one, though they do
    /// nothing in a browser session.
    private static let intendedForBrowsers: [String: String] = [
        "Badge Text visible": "A browser session has no badge.",
        "Initial Use Transparency visible": "A browser window isn't transparent.",
        "Prompt Before Closing 2 visible": "A browser profile has its own Never/Always choice instead.",
        "Snippets Filter visible": "A browser session has no snippets.",
    ]

    private static var allPages: [SettingsPage.Type] {
        locations.map(\.page)
    }

    private static var locations: [SettingsCategory.Location] {
        SettingsNavigation.tree.flatMap(\.pages)
    }

    private static func classicControls(in panes: SettingsPanes.Panes) -> [ClassicControl] {
        var result = [ClassicControl]()
        for pane in panes.settings {
            let scope: SettingReference.Scope = pane is iTermProfilePreferencesBaseViewController ? .profile : .global
            let keyMap = pane.keyMap
            for control in keyMap.keyEnumerator().allObjects {
                guard let info = keyMap.object(forKey: control as AnyObject) as? PreferenceInfo, let key = info.key else {
                    continue
                }
                result.append(ClassicControl(setting: SettingReference(scope: scope, name: key), info: info, pane: pane))
            }
        }
        return result
    }

    // MARK: - Coverage

    func testEveryClassicSettingHasAPlace() throws {
        // Edit Session has a few of the session's own (Prevent Automatic Profile Switching).
        let pages = Self.allPages + SettingsNavigation.editSessionTree.flatMap(\.pages).map(\.page)
        var edited = Set(pages.flatMap { $0.init().define().editedSettings })
        // A synthetic control (several settings shown as one) may be named for the classic
        // window's.
        var identifiers = Set<String>()
        for page in pages {
            for visit in page.init().define().bindingVisits {
                if let identifier = visit.node.binding?.identifier {
                    edited.insert(SettingReference(scope: page.scope, name: identifier))
                    identifiers.insert(identifier)
                }
            }
        }
        let missing = SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel -> [String] in
            guard let panes = SettingsPanes.panes(of: panel) else {
                XCTFail("No panes")
                return []
            }
            return Self.classicControls(in: panes)
                .filter { !edited.contains($0.setting) && Self.notInNewWindow[$0.setting.name] == nil }
                .filter { Self.renamed[$0.setting.name].map { !identifiers.contains($0) } ?? true }
                .map { "\(type(of: $0.pane)): \($0.setting.scope) \($0.setting.name)" }
        }
        XCTAssertEqual(Array(Set(missing)).sorted(), [], "Classic settings with no control in the new window")
    }

    // MARK: - Conditions

    /// A value a setting is changed to, to see what depends on it.
    private struct Perturbation: CustomStringConvertible {
        var setting: SettingReference
        var value: Any

        var description: String { "\(setting.name)=\(value)" }
    }

    /// The new window's pages, each rendered once, for the profile in `model`.
    private final class NewWindow {
        private var controllers = [ObjectIdentifier: SettingsPageViewController]()
        private let model: ProfileModel
        /// The page with a direct control for each setting.
        private var pageForSetting = [SettingReference: SettingsPage.Type]()

        init(model: ProfileModel) {
            self.model = model
            var pages = [SettingReference: SettingsPage.Type]()
            for location in SettingsParityTests.locations {
                let page = location.page
                if let condition = location.visibleCondition,
                   !condition.evaluate(in: controller(for: page)) {
                    // Not shown for this profile (Web, for a terminal profile).
                    continue
                }
                for visit in page.init().define().bindingVisits {
                    if let setting = visit.node.setting, pages[setting] == nil {
                        pages[setting] = page
                    }
                }
            }
            pageForSetting = pages
        }

        func hasControl(for setting: SettingReference) -> Bool {
            pageForSetting[setting] != nil
        }

        private func controller(for page: SettingsPage.Type) -> SettingsPageViewController {
            if let existing = controllers[ObjectIdentifier(page)] {
                return existing
            }
            let controller = SettingsPageViewController(page: page.init(), profileModel: model)
            if page.scope == .profile {
                controller.select(profileGuid: SettingsTestPanel.profileGuid)
            }
            _ = controller.view
            controllers[ObjectIdentifier(page)] = controller
            return controller
        }

        func refresh() {
            for controller in controllers.values {
                controller.form?.refresh(in: controller)
            }
        }

        /// Whether the control for `setting` is enabled and visible, if there is one.
        func state(of setting: SettingReference) -> (enabled: Bool, visible: Bool)? {
            guard let page = pageForSetting[setting] else {
                return nil
            }
            let controller = controller(for: page)
            guard let form = controller.form, let view = form.control(for: setting) else {
                return nil
            }
            form.refresh(in: controller)
            return ((view as? NSControl)?.isEnabled ?? true, !view.isHiddenOrHasHiddenAncestor)
        }
    }

    private static func classicState(of control: ClassicControl) -> (enabled: Bool, visible: Bool)? {
        guard let view = control.info.control else {
            return nil
        }
        // Up to the pane's view: a tab that isn't selected isn't in the window.
        var hidden = false
        var current: NSView? = view
        while let ancestor = current, ancestor !== control.pane.view {
            hidden = hidden || ancestor.isHidden
            current = ancestor.superview
        }
        return ((view as? NSControl)?.isEnabled ?? true, !hidden)
    }

    /// The values to try for a classic control's setting: the other state of a checkbox, and
    /// each item of a pop-up.
    private static func perturbations(for control: ClassicControl) -> [Perturbation] {
        // Some controls store something other than their type suggests (a pop-up of strings).
        let defaultValue: Any? = switch control.setting.scope {
        case .global: iTermPreferences.defaultObject(forKey: control.setting.name)
        case .profile: iTermProfilePreferences.defaultObject(forKey: control.setting.name)
        }
        guard defaultValue is NSNumber else {
            return []
        }
        switch control.info.type {
        case .checkbox, .invertedCheckbox:
            return [true, false].map { Perturbation(setting: control.setting, value: NSNumber(value: $0)) }
        case .popup, .unsignedIntegerPopup:
            guard let popup = control.info.control as? NSPopUpButton else {
                return []
            }
            return popup.itemArray.filter { !$0.isSeparatorItem }.map {
                Perturbation(setting: control.setting, value: NSNumber(value: $0.tag))
            }
        default:
            return []
        }
    }

    /// Settings not changed in this test: changing them does something to the machine or the
    /// test process (registers a hotkey, starts a server, moves where settings are loaded from).
    private static let unsafeToChange: Set<String> = [
        "Hotkey", "HotkeyTogglesWindow", "EnableAPIServer", "LoadPrefsFromCustomFolder",
        "NoSyncLoadPrefsFromCustomFolder", "EnableRendezvous",
    ]

    /// The value stored, or nil when the default applies (not the default itself, which putting
    /// back would store).
    private static func value(of setting: SettingReference, in model: ProfileModel) -> Any? {
        switch setting.scope {
        case .global:
            return iTermUserDefaults.userDefaults().object(forKey: setting.name)
        case .profile:
            return model.bookmark(withGuid: SettingsTestPanel.profileGuid)?[setting.name]
        }
    }

    private static func set(_ value: Any?, for setting: SettingReference, in model: ProfileModel) {
        switch setting.scope {
        case .global:
            // Nil removes it, keeping iTermPreferences' caches in step (removing it from the
            // user defaults directly would leave them stale).
            iTermPreferences.setObject(value is NSNull ? nil : value, forKey: setting.name)
        case .profile:
            guard let profile = model.bookmark(withGuid: SettingsTestPanel.profileGuid) else {
                return
            }
            if let value, !(value is NSNull) {
                iTermProfilePreferences.setObject(value, forKey: setting.name, inProfile: profile, model: model)
            } else {
                // Unset again, so it's the default.
                model.setObject(nil, forKey: setting.name, inBookmark: profile)
                model.postChangeNotification()
            }
        }
    }

    func testControlsAreEnabledAndShownWhenTheClassicOnesAre() throws {
        checkConditions(SettingsTestPanel.makeProfileModel(), intended: Self.intendedDifferences)
    }

    func testControlsAreEnabledAndShownWhenTheClassicOnesAreForBrowserProfiles() throws {
        checkConditions(SettingsTestPanel.makeProfileModel(values: [KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeBrowserValue]),
                        intended: Self.intendedDifferences.merging(Self.intendedForBrowsers) { first, _ in first })
    }

    private func checkConditions(_ model: ProfileModel, intended: [String: String],
                                 file: StaticString = #filePath, line: UInt = #line) {
        let differences = SettingsTestPanel.withPanel(profileModel: model) { panel -> [String] in
            guard let panes = SettingsPanes.panes(of: panel) else {
                XCTFail("No panes")
                return []
            }
            let newWindow = NewWindow(model: model)
            let controls = Self.classicControls(in: panes).filter { newWindow.hasControl(for: $0.setting) }
            let byPane = Dictionary(grouping: controls) { ObjectIdentifier($0.pane) }
            var differences = Set<String>()
            func compare(_ paneControls: [ClassicControl], when condition: String) {
                let pane = paneControls[0].pane
                // As the classic window does when a setting changes elsewhere: show each value
                // (which runs its observer) and update what's enabled.
                for control in Self.classicControls(in: panes) where control.pane === pane {
                    pane.updateValue(for: control.info)
                }
                pane.updateEnabledState()
                newWindow.refresh()
                for control in paneControls {
                    guard let classic = Self.classicState(of: control),
                          let new = newWindow.state(of: control.setting) else {
                        continue
                    }
                    // A hidden control's enabled state doesn't matter.
                    if classic.visible, new.visible, classic.enabled != new.enabled {
                        differences.insert("\(control.setting.name) enabled: classic \(classic.enabled), new \(new.enabled) when \(condition)")
                    }
                    if classic.visible != new.visible {
                        differences.insert("\(control.setting.name) visible: classic \(classic.visible), new \(new.visible) when \(condition)")
                    }
                }
            }
            // In a fixed order, so a failure happens again when the test is run again.
            for paneControls in byPane.values.sorted(by: { String(describing: type(of: $0[0].pane)) < String(describing: type(of: $1[0].pane)) }) {
                compare(paneControls, when: "defaults")
                let paneSettings = Self.classicControls(in: panes).filter { $0.pane === paneControls[0].pane }
                for perturbing in paneSettings where !Self.unsafeToChange.contains(perturbing.setting.name) {
                    let original = Self.value(of: perturbing.setting, in: model)
                    defer {
                        Self.set(original, for: perturbing.setting, in: model)
                    }
                    for perturbation in Self.perturbations(for: perturbing) {
                        Self.set(perturbation.value, for: perturbation.setting, in: model)
                        compare(paneControls, when: perturbation.description)
                    }
                }
            }
            return differences.sorted()
        }
        let unexpected = differences.filter { difference in
            !intended.keys.contains { difference.hasPrefix($0 + ":") }
        }
        XCTAssertEqual(unexpected, [], "Controls enabled or shown differently in the two windows", file: file, line: line)
    }
}
