//
//  SettingsSearch.swift
//  iTerm2
//
//  Search for the new Settings window (docs/settings-rewrite.md, “Window and navigation”). Until
//  every page is converted, it uses the classic window's search index, which covers every
//  setting: its documents are found where they are in SettingsNavigation.tree, so a result shows
//  its page (or the placeholder for a page that hasn't been converted).
//

import AppKit

/// A setting found by search.
struct SettingsSearchResult: Equatable {
    var title: String
    /// The place it's in, outermost category first: a page or a placeholder.
    var identifierPath: [String]
    /// Its identifier in the classic window's search index, which opens the classic window to it.
    var key: String
    /// What the page's form knows it by, if it's on a converted page: a setting's key or a
    /// synthetic binding's id (SettingsBinding.identifier).
    var bindingIdentifier: String?
}

protocol SettingsSearching: AnyObject {
    func results(for query: String) -> [SettingsSearchResult]
}

/// Searches the classic window's index. The first search loads the classic window (without
/// showing it), as searching in the classic window does.
final class ClassicSettingsSearch: SettingsSearching {
    private let tree: [SettingsCategory]
    private let panel: () -> PreferencePanel
    /// Where each document is, by owner and identifier, since finding it walks the owner's views.
    private var identifierPaths = [String: [String]]()

    /// Where each classic pane's settings are in the new window's navigation, by the pane's view
    /// controller (a document's owner).
    static let ownerPlaces: [String: [String]] = [
        "GeneralPreferencesViewController": ["general"],
        "AppearancePreferencesViewController": ["appearance"],
        "KeysPreferencesViewController": ["keys"],
        "PointerPreferencesViewController": ["pointer"],
        "iTermAdvancedSettingsViewController": ["advanced"],
        // Top-level places, found by the tab's title (Actions or Snippets).
        "iTermShortcutsViewController": [],
        "ProfilesGeneralPreferencesViewController": ["profiles", "profiles.general"],
        "ProfilesColorsPreferencesViewController": ["profiles", "profiles.colors"],
        "ProfilesTextPreferencesViewController": ["profiles", "profiles.text"],
        "ProfilesWebPreferencesViewController": ["profiles", "profiles.web"],
        "ProfilesWindowPreferencesViewController": ["profiles", "profiles.window"],
        "ProfilesTerminalPreferencesViewController": ["profiles", "profiles.terminal"],
        "ProfilesSessionPreferencesViewController": ["profiles", "profiles.session"],
        "ProfilesKeysPreferencesViewController": ["profiles", ProfilesModifierKeysPage.identifier],
        "ProfilesAdvancedPreferencesViewController": ["profiles"],
    ]

    /// Classic tabs whose settings moved out from under their pane's place: by the pane's view
    /// controller, the tab view item's object ID in PreferencePanel.xib (whose label, in the
    /// user's language, is the tab's), its label in English (which is in the XIB, not a strings
    /// table), and where its settings are now.
    static let movedTabs: [String: [(tabItemID: String, english: String, path: [String])]] = [
        // General › AI is top-level.
        // General › AI is top-level, Selection is Clipboard, Window is on Appearance › Windows,
        // and Magic is split between Performance and Python API.
        "GeneralPreferencesViewController": [("Dfb-0Q-dGX", "AI", ["ai"]),
                                             ("3Jf-X1-Drt", "Selection", [ClipboardPage.identifier]),
                                             ("cmW-ac-GOQ", "Window", ["appearance", AppearanceWindowsPage.identifier]),
                                             ("a3F-w8-ggT", "Magic", ["general", GeneralPerformancePage.identifier])],
        // Profiles › Keys › General and Key Bindings are places of their own under Profiles.
        "ProfilesKeysPreferencesViewController": [("Aba-Zo-uvC", "General", ["profiles", ProfilesModifierKeysPage.identifier]),
                                                  ("Vbb-kB-WbF", "Key Bindings", ["profiles", ProfilesKeyBindingsPage.identifier])],
    ]

    /// Where a document in a classic tab is when its tab moved (movedTabs), with the labels of
    /// the tabs inside that one.
    static func movedPlace(owner: String, tabLabels: [String]) -> (path: [String], tabLabels: [String])? {
        guard let first = tabLabels.first,
              let moved = movedTabs[owner]?.first(where: {
                  Bundle.main.localizedString(forKey: $0.tabItemID + ".label", value: $0.english, table: "PreferencePanel") == first
              }) else {
            return nil
        }
        return (moved.path, Array(tabLabels.dropFirst()))
    }

    /// Classic Profiles › Advanced controls that have pages of their own in the new window, by
    /// their search index identifiers, with the page's node for each.
    static let movedClassicDocuments = [
        "NoUserDefaultTriggers": "triggers.editor",
        "NoUserDefaultSmartSelection": "smartSelection.editor",
        "NoUserDefaultAutomaticProfileSwitching": "automaticSwitching.rules",
        "NoUserDefaultSemanticHistory": "semanticHistory.editor",
        kPreferenceKeyActions: "actions.editor",
        kPreferenceKeySnippets: "snippets.editor",
        // Classic Profiles › Keys › Configure… (its hotkey window's sheet).
        "NoUserDefaultConfigureHotkeyWindow": "hotkey.shortcut",
        // Classic Profiles › Session › Configure Status Bar….
        "NoUserDefaultConfigureStatusBar": "session.configureStatusBar",
    ]

    /// The types of profile whose settings are found (as the classic window finds those of the
    /// profile it shows).
    private let profileTypes: () -> ProfileType

    init(tree: [SettingsCategory],
         panel: @escaping () -> PreferencePanel = { PreferencePanel.sharedInstance() },
         profileTypes: @escaping () -> ProfileType = {
             (ProfileModel.sharedInstance().defaultProfile() as NSDictionary?)?.profileType ?? .all
         }) {
        self.tree = tree
        self.panel = panel
        self.profileTypes = profileTypes
    }

    /// The panel identifierPaths is for: documents for controls without a key get new
    /// identifiers when a panel loads.
    private weak var lastPanel: PreferencePanel?

    func results(for query: String) -> [SettingsSearchResult] {
        let panel = panel()
        if panel !== lastPanel {
            identifierPaths.removeAll()
            lastPanel = panel
        }
        let documents = panel.searchDocuments(matchingQuery: query, allowedProfileTypes: profileTypes())
        var seen = Set<[String]>()
        return documents.compactMap { document in
            guard let result = result(for: document, in: panel),
                  seen.insert([result.title, result.key] + result.identifierPath).inserted else {
                // Advanced settings are one document per setting, all with the same name and
                // identifier: one result is enough.
                return nil
            }
            return result
        }
    }

    /// Where a document is in the navigation, or nil if it can't be found (which a test checks
    /// doesn't happen).
    func result(for document: iTermPreferencesSearchDocument, in panel: PreferencePanel) -> SettingsSearchResult? {
        if document.identifier == kPreferenceKeyAddBonjourHostsToProfiles {
            // In the Profiles list's actions menu, not on a page.
            return SettingsSearchResult(title: document.displayName,
                                        identifierPath: ["profiles", ProfilesGeneralPage.identifier],
                                        key: document.identifier,
                                        bindingIdentifier: SettingsProfileListViewController.bonjourSearchIdentifier)
        }
        if let (location, binding) = convertedPage(for: Self.movedClassicDocuments[document.identifier] ?? document.identifier) {
            return SettingsSearchResult(title: document.displayName,
                                        identifierPath: location.identifierPath,
                                        key: document.identifier,
                                        bindingIdentifier: binding)
        }
        let cacheKey = document.ownerIdentifier + "\n" + document.identifier
        if let path = identifierPaths[cacheKey] {
            return SettingsSearchResult(title: document.displayName, identifierPath: path, key: document.identifier)
        }
        let owner = document.ownerIdentifier
        guard let ownerPath = Self.ownerPlaces[owner] else {
            DLog("No place for the owner of \(document.identifier): \(owner)")
            return nil
        }
        let viewController = panel.viewController(forDocumentOwnerIdentifier: owner)
        var tabLabels = [String]()
        if let viewController = viewController as? iTermPreferencesBaseViewController {
            // Not found (some controls are in popovers): the pane's first page.
            tabLabels = Self.tabLabels(toDocument: document, in: viewController) ?? []
        }
        var placePath = ownerPath
        if let moved = Self.movedPlace(owner: owner, tabLabels: tabLabels) {
            placePath = moved.path
            tabLabels = moved.tabLabels
        }
        guard let path = Self.leafPath(in: tree, below: placePath, tabLabels: tabLabels) else {
            DLog("No place under \(ownerPath) for \(document.identifier)")
            return nil
        }
        identifierPaths[cacheKey] = path
        return SettingsSearchResult(title: document.displayName, identifierPath: path, key: document.identifier)
    }

    /// Converted pages' controls by setting key and binding id, with what the form knows each by.
    /// Built on the first search, since it defines every converted page.
    private lazy var convertedControls: [String: (SettingsCategory.Location, String)] = {
        var result = [String: (SettingsCategory.Location, String)]()
        for location in tree.flatMap(\.pages) {
            location.page.init().define().walk { visit in
                // Custom views and buttons, by their identifiers.
                if visit.node.binding == nil, let id = visit.node.identifier, result[id] == nil {
                    result[id] = (location, id)
                }
                guard let binding = visit.node.binding else {
                    return
                }
                for name in [binding.identifier, binding.reference?.name].compactMap({ $0 }) where result[name] == nil {
                    result[name] = (location, binding.identifier)
                }
            }
        }
        return result
    }()

    /// The converted page with a control for this setting, and what its form knows it by.
    private func convertedPage(for identifier: String) -> (SettingsCategory.Location, String)? {
        convertedControls[identifier]
    }

    /// The labels of the tabs (and inner tabs) a document's control is in, in its pane. Nil if the
    /// control isn't found.
    static func tabLabels(toDocument document: iTermPreferencesSearchDocument,
                          in viewController: iTermPreferencesBaseViewController) -> [String]? {
        guard let target = viewController.viewForSearchDocument(withIdentifier: document.identifier) else {
            return nil
        }
        return tabLabels(in: viewController.view) { $0 === target }
    }

    /// The labels of the tabs between `root` and the first view that matches, looking in every
    /// tab, not only the selected ones.
    static func tabLabels(in root: NSView, where matches: (NSView) -> Bool) -> [String]? {
        if matches(root) {
            return []
        }
        if let tabView = root as? NSTabView {
            for item in tabView.tabViewItems {
                if let view = item.view, let labels = tabLabels(in: view, where: matches) {
                    return [item.label] + labels
                }
            }
            return nil
        }
        for subview in root.subviews {
            if let labels = tabLabels(in: subview, where: matches) {
                return labels
            }
        }
        return nil
    }

    /// The place to show for something in a classic pane: the place under `ownerPath` whose
    /// titles match the tabs it's in (the navigation follows the classic window's tabs, and their
    /// titles are the same strings), or the first place there if they don't match.
    static func leafPath(in tree: [SettingsCategory], below ownerPath: [String], tabLabels: [String]) -> [String]? {
        var level = tree
        var path = [String]()
        var place: SettingsCategory?
        for identifier in ownerPath {
            guard let next = level.first(where: { $0.identifier == identifier }) else {
                return nil
            }
            path.append(identifier)
            place = next
            level = next.children
        }
        for label in tabLabels {
            guard let next = level.first(where: { String(localized: $0.title) == label }) else {
                break
            }
            path.append(next.identifier)
            place = next
            level = next.children
        }
        guard place != nil else {
            return nil
        }
        // Down to a page or placeholder.
        while let current = place, case .categories(let children) = current.content {
            guard let first = children.first else {
                return nil
            }
            path.append(first.identifier)
            place = first
        }
        return path
    }
}

/// Search in Edit Session: the results under Profiles, where they are in Edit Session's sidebar
/// (SettingsNavigation.editSessionTree, Profiles' places at the top level). A setting that Edit
/// Session's own General page has goes there; the rest of Profiles › General's are left out, since
/// that page isn't in Edit Session. A setting whose control Edit Session hides is left out too.
final class EditSessionSettingsSearch: SettingsSearching {
    private let base: SettingsSearching

    /// `base` searches SettingsNavigation.tree.
    init(_ base: SettingsSearching) {
        self.base = base
    }

    /// Where a setting's control is in Edit Session.
    struct Entry: Equatable {
        var identifierPath: [String]
        /// What to highlight: the control's binding or the custom view's node identifier.
        var nodeIdentifier: String
        /// Its visibility condition can't hold while editing a session.
        var hiddenInEditSession: Bool
    }

    /// The controls on Edit Session's pages, by the key (or synthetic id) of what they edit. A
    /// custom view counts for the settings it edits only if it's in a labeled row (such as the
    /// session title's menu), so that a view that only depends on a setting (the profile
    /// chooser) isn't taken for its control.
    static let entries: [String: Entry] = {
        var result = [String: Entry]()
        for location in SettingsNavigation.editSessionTree.flatMap(\.pages) {
            location.page.init().define().walk { visit in
                let keys: [String]
                let nodeIdentifier: String
                if let binding = visit.node.binding {
                    keys = [binding.reference?.name ?? binding.identifier]
                    nodeIdentifier = binding.identifier
                } else if let identifier = visit.node.identifier, visit.rowLabel != nil {
                    keys = visit.node.editedSettings.map(\.name)
                    nodeIdentifier = identifier
                } else {
                    return
                }
                let entry = Entry(identifierPath: location.identifierPath,
                                  nodeIdentifier: nodeIdentifier,
                                  hiddenInEditSession: visit.visibleCondition?.excludesEditingCurrentSession ?? false)
                for key in keys {
                    // A shown control wins over a hidden one.
                    if let existing = result[key], !existing.hiddenInEditSession || entry.hiddenInEditSession {
                        continue
                    }
                    result[key] = entry
                }
            }
        }
        return result
    }()

    func results(for query: String) -> [SettingsSearchResult] {
        base.results(for: query).compactMap { result in
            guard result.identifierPath.count > 1, result.identifierPath.first == "profiles" else {
                return nil
            }
            if let entry = Self.entries[result.key] ?? result.bindingIdentifier.flatMap({ Self.entries[$0] }) {
                if entry.hiddenInEditSession {
                    return nil
                }
                var copy = result
                copy.identifierPath = entry.identifierPath
                copy.bindingIdentifier = entry.nodeIdentifier
                return copy
            }
            guard result.identifierPath[1] != "profiles.general" else {
                return nil
            }
            var copy = result
            copy.identifierPath.removeFirst()
            return copy
        }
    }
}

private extension SettingsCategory {
    var children: [SettingsCategory] {
        if case .categories(let children) = content {
            return children
        }
        return []
    }
}
