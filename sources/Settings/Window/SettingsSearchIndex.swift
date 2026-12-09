//
//  SettingsSearchIndex.swift
//  iTerm2
//
//  The new Settings window's search documents, made from its pages, as the classic window's are
//  made from its controls (iTermPreferencesBaseViewController's defineControl: and
//  addViewToSearchIndex:, and iTermAdvancedSettingsViewController's documents). They're indexed
//  by the same engine (iTermPreferencesSearchEngine), so the two windows find the same settings
//  by the same words (ModernTests/SettingsSearchIndexTests.swift checks).
//

import AppKit

/// A search document and the control it's for.
struct SettingsSearchEntry {
    var document: iTermPreferencesSearchDocument
    var location: SettingsCategory.Location
    /// What the page's form knows the control by (a binding's or node's identifier), or nil to
    /// show the page without highlighting anything.
    var nodeIdentifier: String?
    /// The settings the control edits.
    var edits: [SettingReference]
}

/// A search document a page or node adds of its own, and the node to highlight for it.
struct SettingsSearchDocument {
    var document: iTermPreferencesSearchDocument
    var nodeIdentifier: String?
    var edits: [SettingReference] = []
}

enum SettingsSearchIndex {
    /// Every page's documents, in the tree's order. `editingSession` is whether the tree is
    /// Edit Session's: its controls hidden while editing a session are left out, and otherwise
    /// those shown only then are.
    static func entries(in tree: [SettingsCategory], editingSession: Bool = false) -> [SettingsSearchEntry] {
        let context = SettingsSearchContext()
        return tree.flatMap(\.pages).flatMap { location in
            entries(on: location, context: context, editingSession: editingSession)
        }
    }

    /// One page's documents.
    static func entries(on location: SettingsCategory.Location,
                        context: SettingsNodeContext,
                        editingSession: Bool = false) -> [SettingsSearchEntry] {
        let page = location.page.init()
        let pageTypes = profileTypes(for: location.visibleCondition)
        var result = [SettingsSearchEntry]()
        // A row's help is about the controls in it.
        var rowHelp = [String: String]()
        page.define().walk { visit in
            if case .row(let label, _) = visit.node.kind, case .text(let help)? = visit.node.help?.content {
                rowHelp[label.string] = String(localized: help)
            }
            if let visible = visit.visibleCondition,
               editingSession ? visible.excludesEditingCurrentSession : visible.requiresEditingCurrentSession {
                return
            }
            let help = visit.rowLabel.flatMap { rowHelp[$0.string] }
            // Where it is (the page and the sections it's in) finds it too, as a control's short
            // label (“Blink” on Cursor) is read in context.
            let surroundings = location.titlePath.map { String(localized: $0) } + visit.path.map(\.string)
            for document in documents(for: visit, rowHelp: help, surroundings: surroundings,
                                      context: context, pageTypes: pageTypes) {
                result.append(SettingsSearchEntry(document: document.document,
                                                  location: location,
                                                  nodeIdentifier: document.nodeIdentifier,
                                                  edits: document.edits))
            }
        }
        for extra in page.additionalSearchDocuments(context: context) {
            if extra.document.profileTypes != pageTypes {
                it_assert(pageTypes.isSuperset(of: extra.document.profileTypes),
                          "\(location.page.identifier): a document for profiles the page isn't shown for")
            }
            result.append(SettingsSearchEntry(document: extra.document,
                                              location: location,
                                              nodeIdentifier: extra.nodeIdentifier,
                                              edits: extra.edits))
        }
        return result
    }

    /// The types of profile a condition can hold for, considering only its profile type tests
    /// (anything else might hold for either).
    static func profileTypes(for condition: SettingsCondition?) -> ProfileType {
        guard let condition else {
            return .all
        }
        switch condition {
        case .profileType(let types):
            return types
        case .all(let conditions):
            return conditions.reduce(ProfileType.all) { $0.intersection(profileTypes(for: $1)) }
        case .any(let conditions):
            return conditions.reduce(ProfileType()) { $0.union(profileTypes(for: $1)) }
        case .not(.profileType(let types)):
            return ProfileType.all.subtracting(types)
        case .setting, .state, .editingCurrentSession, .editingTmuxSession, .custom, .not, .always:
            return .all
        }
    }

    /// The documents for one node: one for a searchable control (or a custom view in a labeled
    /// row that edits settings), plus any it adds of its own (searchDocument(_:)).
    static func documents(for visit: SettingsNodeVisit,
                          rowHelp: String?,
                          surroundings: [String],
                          context: SettingsNodeContext,
                          pageTypes: ProfileType) -> [SettingsSearchDocument] {
        let node = visit.node
        let types = pageTypes.intersection(profileTypes(for: visit.visibleCondition))
        var result = [SettingsSearchDocument]()
        if !node.unsearchable {
            if let binding = node.binding {
                if let document = controlDocument(for: visit, identifier: binding.reference?.name ?? binding.identifier,
                                                  rowHelp: rowHelp, surroundings: surroundings, context: context, types: types) {
                    result.append(SettingsSearchDocument(document: document,
                                                         nodeIdentifier: binding.identifier,
                                                         edits: node.editedSettings))
                }
            } else if let identifier = node.identifier, Self.isSearchableWithoutBinding(node),
                      let document = controlDocument(for: visit, identifier: identifier,
                                                     rowHelp: rowHelp, surroundings: surroundings, context: context, types: types) {
                result.append(SettingsSearchDocument(document: document,
                                                     nodeIdentifier: identifier,
                                                     edits: node.editedSettings))
            }
        }
        for extra in node.searchDocuments {
            let document = iTermPreferencesSearchDocument(displayName: extra.displayName.string,
                                                          identifier: extra.identifier,
                                                          keywordPhrases: (extra.keywordPhrases + node.searchKeywords).map(\.string) + surroundings,
                                                          profileTypes: types)
            result.append(SettingsSearchDocument(document: document,
                                                 nodeIdentifier: extra.nodeIdentifier ?? node.identifier ?? node.binding?.identifier,
                                                 edits: extra.edits))
        }
        return result
    }

    /// A node that edits nothing directly has a document if it's about settings (a custom view
    /// or button that edits them) or has a name for search (a button that opens a sheet), as the
    /// classic window's panes added documents for such buttons and views.
    private static func isSearchableWithoutBinding(_ node: SettingsNode) -> Bool {
        switch node.kind {
        case .custom:
            return !node.editedSettings.isEmpty
        case .button, .popover, .sheet:
            return node.displayName != nil || !node.editedSettings.isEmpty
        case .section, .group, .row, .checkbox, .popup, .slider, .textField, .comboBox, .tokenField, .colorWell, .label:
            return false
        }
    }

    private static let labelPunctuation = CharacterSet(charactersIn: ": …")

    /// A control's document, named and described as the classic window names and describes its
    /// control (displayNameForControl:relatedView:type:phrases:): its title or its row's label,
    /// its tooltip and help (the classic window's tooltips), and its choices.
    private static func controlDocument(for visit: SettingsNodeVisit,
                                        identifier: String,
                                        rowHelp: String?,
                                        surroundings: [String],
                                        context: SettingsNodeContext,
                                        types: ProfileType) -> iTermPreferencesSearchDocument? {
        let node = visit.node
        var phrases = [String]()
        var displayName: String?
        if let toolTip = node.toolTip?.string {
            phrases.append(toolTip)
        }
        if case .text(let help)? = node.help?.content {
            phrases.append(String(localized: help))
        } else if let rowHelp {
            phrases.append(rowHelp)
        }
        phrases.append(contentsOf: node.searchKeywords.map(\.string))
        switch node.kind {
        case .checkbox(let title, _, _):
            displayName = title.string
            phrases.append(title.string)
        case .popup(_, let items, _, let style):
            let titles = Self.titles(of: items, context: context)
            if style == .menu, let first = titles.first {
                // The classic window names a popup with no label for its selected item.
                displayName = first
            }
            phrases.append(contentsOf: titles)
        case .slider:
            phrases.append(String(localized: "PreferencesBase.Slider", defaultValue: "slider", comment: "Search phrase for a slider control"))
        case .colorWell:
            phrases.append(String(localized: "PreferencesBase.Color", defaultValue: "color", comment: "Search phrase for a color control"))
        case .textField(_, _, let placeholder):
            if let placeholder = placeholder?.string {
                phrases.append(placeholder)
            }
        case .comboBox(_, let suggestions):
            phrases.append(contentsOf: Self.titles(of: suggestions, context: context))
        case .button(let title, _), .popover(let title, _), .sheet(let title, _):
            displayName = title.string
            phrases.append(title.string)
        case .tokenField, .section, .group, .row, .label, .custom:
            break
        }
        if let label = visit.rowLabel?.string {
            let trimmed = label.trimmingCharacters(in: labelPunctuation)
            phrases.append(trimmed)
            displayName = trimmed
        }
        if let forced = node.displayName?.string {
            displayName = forced
            phrases.append(forced)
        }
        // A control with no title of its own (a field under the menu it refines, or radio
        // buttons) is named for what it's in.
        if displayName == nil, let enclosing = visit.path.last?.string {
            displayName = enclosing
            phrases.append(enclosing)
        }
        guard let name = displayName?.trimmingCharacters(in: labelPunctuation), !name.isEmpty else {
            DLog("No display name for \(identifier)")
            return nil
        }
        return iTermPreferencesSearchDocument(displayName: name,
                                              identifier: identifier,
                                              keywordPhrases: phrases + surroundings,
                                              profileTypes: types)
    }

    private static func titles(of items: SettingsPopupItems, context: SettingsNodeContext) -> [String] {
        let built: [SettingsPopupItem]
        switch items {
        case .fixed(let fixed):
            built = fixed
        case .lazy(_, let build):
            built = build(context)
        }
        return built.compactMap { item in
            switch item.kind {
            case .value(let title, _), .action(let title, _):
                return title.string
            case .separator:
                return nil
            }
        }
    }
}

/// A document a node adds to search besides its control's (for a button or custom view, or for
/// another name for the same control).
struct SettingsSearchDocumentSpec {
    var displayName: SettingsText
    /// Its identifier in the index; also what search results name it by.
    var identifier: String
    var keywordPhrases: [SettingsText]
    /// What to highlight when it's chosen, if not the node itself.
    var nodeIdentifier: String?
    /// Settings it's about.
    var edits: [SettingReference] = []
}

/// Answers the questions page definitions ask while search documents are made (a lazy popup's
/// items) without a page or profile to answer them from: settings read as unset.
private final class SettingsSearchContext: SettingsNodeContext {
    var window: NSWindow? { nil }
    func set(_ value: Any?, for setting: SettingReference) {}
    func value(of setting: SettingReference) -> Any? { nil }
    func storedValue(of setting: SettingReference) -> Any? { nil }
    func isTrue(_ state: SettingsStateID) -> Bool { false }
    var profileType: ProfileType? { nil }
    var isEditingCurrentSession: Bool { false }
    var isEditingTmuxSession: Bool { false }
}
