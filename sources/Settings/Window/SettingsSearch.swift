//
//  SettingsSearch.swift
//  iTerm2
//
//  Search for the new Settings window (docs/settings-rewrite.md, “Window and navigation”). Its
//  documents come from the pages (SettingsSearchIndex), so searching never loads the classic
//  window; a result shows its page and highlights the control.
//
import AppKit

/// A setting found by search.
struct SettingsSearchResult: Equatable {
    var title: String
    /// The place it's in, outermost category first.
    var identifierPath: [String]
    /// Its identifier in the search index: a setting's key, or a node's identifier.
    var key: String
    /// What the page's form knows it by, to highlight: a setting's key, a synthetic binding's
    /// id (SettingsBinding.identifier), or a node's identifier. Nil shows the page.
    var bindingIdentifier: String?
}

protocol SettingsSearching: AnyObject {
    func results(for query: String) -> [SettingsSearchResult]
}

/// Searches the new window's pages: their search documents (SettingsSearchIndex), indexed by the
/// classic window's engine, so both windows find the same settings by the same words. Neither
/// loads nor reads the classic window.
final class PagesSettingsSearch: SettingsSearching {
    private let tree: [SettingsCategory]
    /// The types of profile whose settings are found (as the classic window finds those of the
    /// profile it shows).
    private let profileTypes: () -> ProfileType

    init(tree: [SettingsCategory],
         profileTypes: @escaping () -> ProfileType = {
             (ProfileModel.sharedInstance().defaultProfile() as NSDictionary?)?.profileType ?? .all
         }) {
        self.tree = tree
        self.profileTypes = profileTypes
    }

    /// Built on the first search, since it defines every page.
    private lazy var index: (engine: iTermPreferencesSearchEngine, entries: [NSNumber: SettingsSearchEntry]) = {
        let engine = iTermPreferencesSearchEngine()
        var entries = [NSNumber: SettingsSearchEntry]()
        SettingsSignposts.measureBuildSearchIndex {
            for entry in SettingsSearchIndex.entries(in: tree) {
                engine.addDocument(toIndex: entry.document)
                entries[entry.document.docid] = entry
            }
        }
        DLog("Indexed \(entries.count) search documents")
        return (engine, entries)
    }()

    func results(for query: String) -> [SettingsSearchResult] {
        let index = index
        let documents = index.engine.documents(matchingQuery: query, allowedProfileTypes: profileTypes())
        var seen = Set<[String]>()
        return documents.compactMap { document in
            guard let entry = index.entries[document.docid] else {
                it_fatalError("No entry for \(document)")
            }
            let result = SettingsSearchResult(title: document.displayName,
                                              identifierPath: entry.location.identifierPath,
                                              key: document.identifier,
                                              bindingIdentifier: entry.nodeIdentifier)
            // Advanced settings are one document per setting, all with the same name and
            // identifier: one result is enough.
            guard seen.insert([result.title, result.key] + result.identifierPath).inserted else {
                return nil
            }
            return result
        }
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
