//
//  SettingsPath.swift
//  iTerm2SharedARC
//
//  Where something is in Settings, as text to tell the user (“Settings › General › Magic › GPU
//  rendering”), for whichever Settings window is in use. Text that names a place in Settings
//  builds it here rather than spelling it out, so it stays right when settings move and in both
//  windows.
//
//  Put the path in a sentence as a quoted name, and have translators frame it with words that
//  take the grammatical case themselves (as in “unter „%@“” or “в разделе «%@»”), so the path
//  itself never needs to change form.
//

import AppKit

/// Something in Settings that text can point to.
enum SettingsLocation: Hashable {
    /// A setting, by its key: its page and the control that edits it.
    case setting(String)
    /// A page, by its identifier in the new window's navigation (SettingsPage.identifier).
    case page(String)
    /// A control with no setting of its own (a button, a custom view), by its node identifier.
    case control(String)
}

enum SettingsPath {
    /// Which window's names to use.
    enum Window {
        case new
        /// The classic window, from its panel (which is loaded to find the names).
        case classic(PreferencePanel)

        /// The classic window's names if its panel is loaded already, and otherwise the new
        /// window's.
        case classicIfLoaded(PreferencePanel)

        static var current: Window {
            iTermAdvancedSettingsModel.useNewSettingsWindow() ? .new : .classic(PreferencePanel.sharedInstance())
        }

        /// Like `current`, but never loads the classic panel (its whole nib), for text that may
        /// never be shown, such as a log line.
        static var currentWithoutLoading: Window {
            iTermAdvancedSettingsModel.useNewSettingsWindow() ? .new : .classicIfLoaded(PreferencePanel.sharedInstance())
        }
    }

    static let separator = " › "

    /// The path to show the user, or just “Settings” if the location can't be found.
    static func string(for location: SettingsLocation, in window: Window = .current) -> String {
        let components = self.components(for: location, in: window) ?? []
        if components.isEmpty {
            DLog("No path for \(location)")
        }
        return ([root] + components).joined(separator: separator)
    }

    /// The names after “Settings”, or nil if the location isn't found.
    static func components(for location: SettingsLocation, in window: Window) -> [String]? {
        switch window {
        case .new:
            return newComponents(for: location)
        case .classic(let panel):
            return classicComponents(for: location, panel: panel) ?? newComponents(for: location)
        case .classicIfLoaded(let panel):
            return components(for: location, in: panel.isWindowLoaded ? .classic(panel) : .new)
        }
    }

    private static var root: String {
        String(localized: "Settings.Path.Root",
               defaultValue: "Settings",
               comment: "First part of a path to a setting shown to the user, as in “Settings › General › Magic”: the name of the Settings window")
    }

    /// A title as it reads in a path: without the colon a row's label ends with.
    private static func trimmed(_ title: String) -> String {
        var result = title.trimmingCharacters(in: .whitespaces)
        for colon in [":", "："] where result.hasSuffix(colon) {
            result.removeLast()
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    // MARK: - The new window

    /// Paths found in the new window, which never change while iTerm2 runs. Finding one makes
    /// every page's nodes until it's found, too slow for text built often (such as the title of
    /// a notice for each clipboard access refused).
    private static let newComponentsCache = MutableAtomicObject<[SettingsLocation: [String]?]>([:])
    /// How many times a path was looked for in the pages, for tests.
    static let newComponentsSearches = MutableAtomicObject<Int>(0)

    private static func newComponents(for location: SettingsLocation) -> [String]? {
        if let cached = newComponentsCache.value[location] {
            return cached
        }
        let result = uncachedNewComponents(for: location)
        newComponentsSearches.mutate { $0 + 1 }
        newComponentsCache.mutate { cache in
            var updated = cache
            updated[location] = .some(result)
            return updated
        }
        return result
    }

    private static func uncachedNewComponents(for location: SettingsLocation) -> [String]? {
        for place in SettingsNavigation.tree.flatMap(\.pages) {
            let pagePath = place.titlePath.map { String(localized: $0) }
            if case .page(let identifier) = location {
                if place.page.identifier == identifier {
                    return pagePath
                }
                continue
            }
            var found: String?
            place.page.init().define().walk { visit in
                guard found == nil else {
                    return
                }
                let matches: Bool
                switch location {
                case .setting(let key):
                    matches = visit.node.setting?.name == key || visit.node.binding?.identifier == key
                case .control(let identifier):
                    matches = visit.node.identifier == identifier
                case .page:
                    matches = false
                }
                if matches {
                    found = visit.title.map { trimmed($0.string) } ?? ""
                }
            }
            if let found {
                return found.isEmpty ? pagePath : pagePath + [found]
            }
        }
        if case .setting(let key) = location {
            return advancedComponents(forKey: key)
        }
        return nil
    }

    // MARK: - Advanced settings

    /// An advanced setting with no control on a page of its own: on the Advanced page, where its
    /// row shows its description, by the name its description starts with. Text names one by its
    /// key, as any setting, so the text follows it if it moves to a page.
    private static func advancedComponents(forKey key: String) -> [String]? {
        guard advancedSettingIdentifiers.contains(key),
              let pagePath = newComponents(for: .page(AdvancedPage.identifier)) else {
            return nil
        }
        return pagePath + [advancedSettingNames[key].map { String(localized: $0) }].compactMap { $0 }
    }

    /// The user-defaults keys of the advanced settings.
    private static let advancedSettingIdentifiers: Set<String> = {
        var result = Set<String>()
        iTermAdvancedSettingsModel.enumerateDictionaries { dict in
            if let identifier = dict?[kAdvancedSettingIdentifier] as? String {
                result.insert(identifier)
            }
        }
        return result
    }()

    /// Names of the advanced settings that text points to, as their descriptions begin.
    static let advancedSettingNames: [String: LocalizedStringResource] = [
        // Localization unneeded
        "PreferredBaseDir": LocalizedStringResource("Settings.Path.Advanced.PreferredBaseDir",
                                                    defaultValue: "Folder for config files",
                                                    comment: "Name of the advanced setting for where iTerm2 keeps its config files, as it reads in a path such as “Settings › Advanced › Folder for config files”. Use the words its description in Advanced starts with."),
    ]

    // MARK: - The classic window

    /// From the classic panel's settings (their panes and tabs) and its search index (their
    /// names).
    private static func classicComponents(for location: SettingsLocation, panel: PreferencePanel) -> [String]? {
        // allSettings is empty until the panel's window is loaded.
        _ = panel.window
        switch location {
        case .setting(let key):
            guard let tabs = classicTabs(forKey: key, panel: panel) else {
                return nil
            }
            let name = panel.allSearchDocuments().first { $0.identifier == key }?.displayName
            return tabs + [name.map(trimmed)].compactMap { $0 }
        case .page(let identifier):
            // Where the page's first setting is.
            return keys(onPage: identifier).lazy.compactMap { classicTabs(forKey: $0, panel: panel) }.first
        case .control(let identifier):
            // Where what the control edits is, and the control's name in the new window.
            guard let page = SettingsNavigation.tree.flatMap(\.pages).first(where: { location in
                var found = false
                location.page.init().define().walk { found = found || $0.node.identifier == identifier }
                return found
            }) else {
                return nil
            }
            let tabs = keys(onPage: page.page.identifier).lazy.compactMap { classicTabs(forKey: $0, panel: panel) }.first
            let name = newComponents(for: .control(identifier))?.last
            return tabs.map { $0 + [name].compactMap { $0 } }
        }
    }

    private static func classicTabs(forKey key: String, panel: PreferencePanel) -> [String]? {
        panel.allSettings().first { $0.info.key == key }?.pathComponents
    }

    /// The settings a page's controls edit, in order.
    private static func keys(onPage identifier: String) -> [String] {
        guard let page = SettingsNavigation.tree.flatMap(\.pages).first(where: { $0.page.identifier == identifier }) else {
            return []
        }
        return page.page.init().define().editedSettings.map(\.name)
    }
}

/// For Objective-C: where something is in Settings, as text to show the user.
@objc(iTermSettingsPath)
final class SettingsPathObjC: NSObject {
    @objc(pathToSetting:)
    static func path(toSetting key: String) -> String {
        SettingsPath.string(for: .setting(key))
    }

    @objc(pathToPage:)
    static func path(toPage identifier: String) -> String {
        SettingsPath.string(for: .page(identifier))
    }

    @objc(pathToControl:)
    static func path(toControl identifier: String) -> String {
        SettingsPath.string(for: .control(identifier))
    }
}
