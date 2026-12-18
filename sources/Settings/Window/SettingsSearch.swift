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

extension NSNotification.Name {
    /// Posted by a SettingsSearching (the object) when the same query may now find something
    /// else, so a search being shown should be run again.
    static let settingsSearchIndexDidChange = NSNotification.Name("SettingsSearchIndexDidChange")
}

/// Searches the new window's pages: their search documents (SettingsSearchIndex), indexed by the
/// classic window's engine, so both windows find the same settings by the same words. Neither
/// loads nor reads the classic window.
final class PagesSettingsSearch: SettingsSearching {
    private let tree: [SettingsCategory]
    /// The types of profile whose settings are found (as the classic window finds those of the
    /// profile it shows).
    private let profileTypes: () -> ProfileType
    /// Whether the tree is Edit Session's (SettingsSearchIndex.entries(in:editingSession:)).
    private let editingSession: Bool

    init(tree: [SettingsCategory],
         editingSession: Bool = false,
         profileTypes: @escaping () -> ProfileType = {
             (ProfileModel.sharedInstance().defaultProfile() as NSDictionary?)?.profileType ?? .all
         }) {
        self.tree = tree
        self.editingSession = editingSession
        self.profileTypes = profileTypes
        // The bell sound is found by the installed sounds' names, which a scan of the Sounds
        // folders finds: the index is made again when it does.
        soundsObserver = NotificationCenter.default.addObserver(forName: iTermBellSound.installedSoundsDidChangeNotification,
                                                                object: nil,
                                                                queue: .main) { [weak self] _ in
            self?.indexIsStale()
        }
        iTermBellSound.refreshInstalledSounds()
    }

    deinit {
        if let soundsObserver {
            NotificationCenter.default.removeObserver(soundsObserver)
        }
    }

    private var soundsObserver: NSObjectProtocol?
    private typealias Index = (engine: iTermPreferencesSearchEngine, entries: [NSNumber: SettingsSearchEntry])
    private var cachedIndex: Index?
    /// Test hook: how many times the index has been made.
    private(set) var indexBuildCount = 0

    private func indexIsStale() {
        DLog("Search index is stale")
        cachedIndex = nil
        NotificationCenter.default.post(name: .settingsSearchIndexDidChange, object: self)
    }

    /// Made on the first search, since it defines every page, and again after it goes stale.
    private var index: Index {
        if let cachedIndex {
            return cachedIndex
        }
        let made = makeIndex()
        cachedIndex = made
        indexBuildCount += 1
        return made
    }

    private func makeIndex() -> Index {
        let engine = iTermPreferencesSearchEngine()
        var entries = [NSNumber: SettingsSearchEntry]()
        SettingsSignposts.measureBuildSearchIndex {
            for entry in SettingsSearchIndex.entries(in: tree, editingSession: editingSession) {
                engine.addDocument(toIndex: entry.document)
                entries[entry.document.docid] = entry
            }
        }
        DLog("Indexed \(entries.count) search documents")
        return (engine, entries)
    }

    func results(for query: String) -> [SettingsSearchResult] {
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
