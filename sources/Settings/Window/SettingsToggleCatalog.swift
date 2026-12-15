//
//  SettingsToggleCatalog.swift
//  iTerm2
//
//  The settings shown as checkboxes in the new Settings window that actions may turn on and off:
//  a key binding's Toggle Setting action (SettingPopupView) and the Set Profile Setting trigger
//  (ProfileBoolSettingCatalog). They're read from the pages' definitions, so neither loads the
//  classic Settings window.
//

import Foundation

enum SettingsToggleCatalog {
    struct Entry: Equatable {
        /// The setting's key.
        var key: String
        var isProfile: Bool
        /// What the setting is called: its checkbox's title, or its accessibility name where the
        /// title needs the checkbox's surroundings (two “Apps can change this”).
        var label: String
        /// Where its checkbox is: the page's place in the navigation, then the sections it's in.
        var pathComponents: [String]
        /// The checkbox is on when the setting is off.
        var inverted: Bool
        /// For an inverted checkbox, its name said the way the setting is stored, if it has one.
        var uninvertedLabel: String?
        /// The setting is the checkbox's value, a Bool (not, say, a number a synthetic checkbox
        /// turns on and off), so an action may store a Bool in it.
        var storesBool: Bool
    }

    /// Every eligible checkbox: one that turns a stored setting on and off and isn't
    /// hiddenFromActions, once per setting, sorted by label. Use on the main thread (pages are
    /// defined there).
    static func entries() -> [Entry] {
        it_assert(Thread.isMainThread, "Settings pages are defined on the main thread")
        var result = [Entry]()
        var seen = Set<SettingReference>()
        for location in SettingsNavigation.tree.flatMap(\.pages) {
            let places = location.titlePath.map { String(localized: $0) }
            location.page.init().define().walk { visit in
                let node = visit.node
                guard case .checkbox(let title, let binding, let inverted) = node.kind,
                      !node.hiddenFromActions,
                      let (setting, storesBool) = Self.setting(of: binding, scope: location.page.scope),
                      seen.insert(setting).inserted else {
                    return
                }
                let label = (node.accessibilityName ?? node.displayName ?? title).string
                result.append(Entry(key: setting.name,
                                    isProfile: setting.scope == .profile,
                                    label: label,
                                    pathComponents: places + visit.path.map(\.string),
                                    inverted: inverted,
                                    uninvertedLabel: inverted ? node.uninvertedName?.string : nil,
                                    storesBool: storesBool))
            }
        }
        // Not on a page: a menu item under the Profiles list.
        let profiles = SettingsNavigation.tree.first { $0.identifier == "profiles" }.map { [String(localized: $0.title)] } ?? []
        result.append(Entry(key: kPreferenceKeyAddBonjourHostsToProfiles,
                            isProfile: false,
                            label: String(localized: "Settings.ProfileList.AddBonjourHosts",
                                          defaultValue: "Add Bonjour Hosts to Profiles",
                                          comment: "Menu item under the profile list in Settings, with a checkmark when on: hosts found on the local network with Bonjour get profiles"),
                            pathComponents: profiles,
                            inverted: false,
                            uninvertedLabel: nil,
                            storesBool: true))
        return result.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    /// The stored setting a checkbox turns on and off, and whether it's the checkbox's Bool. A
    /// synthetic checkbox counts if it's named for a stored setting (one changed with a
    /// confirmation, such as the Python API); it stores a Bool only if that setting's default
    /// is one (not, say, a number it turns on and off).
    private static func setting(of binding: SettingsBinding,
                                scope: SettingReference.Scope) -> (SettingReference, Bool)? {
        switch binding {
        case .setting(let setting):
            return (setting, true)
        case .synthetic(let id, _, _):
            let named = SettingReference(scope: scope, name: id)
            guard let value = defaultValue(named) else {
                return nil
            }
            return (named, CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID())
        }
    }

    private static func defaultValue(_ setting: SettingReference) -> Any? {
        switch setting.scope {
        case .global:
            return iTermPreferences.keyHasDefaultValue(setting.name) ? iTermPreferences.defaultObject(forKey: setting.name) : nil
        case .profile:
            return iTermProfilePreferences.keyHasDefaultValue(setting.name) ? iTermProfilePreferences.defaultObject(forKey: setting.name) : nil
        }
    }
}
