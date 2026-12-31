//
//  SettingsPage.swift
//  iTerm2
//
//  A page of Settings and how pages are organized (docs/settings-rewrite.md, “Pages are
//  lightweight objects”). A page is a small object, not a view controller: it describes its
//  settings with define() and may implement a few hooks. A host view controller owns the
//  NSViewController lifecycle and gives the page a PageContext.
//

import AppKit

/// The session Edit Session edits, for pages that change more than its profile (its tab's
/// title, say).
struct SettingsEditedSession {
    /// The session's variables, and its tab's and window's. It goes away with the session.
    weak var scope: (iTermVariableScope & iTermSessionScope)?
    var isTmux = false
}

/// What a page's host provides. Use it on the main thread.
protocol PageContext: SettingsNodeContext {
    /// The unique identifier (guid) of the profile being edited, for a page of profile settings.
    var profileIdentifier: String? { get }

    /// The session being edited, in Edit Session; nil elsewhere.
    var editedSession: SettingsEditedSession? { get }

    /// Which variant of settings with light and dark variants (appearanceVariants) the page
    /// edits when the profile has separate light and dark colors. Changing it shows that
    /// variant's values.
    var editedAppearance: SettingsAppearanceVariant { get set }

    /// Where the profile being edited is (the shared model, or Edit Session's sessions' model).
    var profileModel: ProfileModel { get }

    /// Shows the control for a setting, wherever it is.
    func reveal(_ setting: SettingReference)

    /// Shows a node that has no setting of its own (a button or custom view), by its identifier.
    func reveal(nodeIdentifier: String)

    /// Shows help in a popover attached to `view`.
    func showHelp(_ help: SettingsHelp, from view: NSView)

    func open(_ url: URL)

    /// Saves a profile setting but tells sessions and other windows only every few seconds, for
    /// text still being typed (a trigger's regex or command), so they don't reload on every
    /// keystroke. commitDeferredChanges() tells them now, as choosing another profile and
    /// leaving the page do.
    func setDeferringSideEffects(_ value: Any?, for setting: SettingReference)

    /// Tells sessions and other windows of what setDeferringSideEffects stored.
    func commitDeferredChanges()
}

extension PageContext {
    func setDeferringSideEffects(_ value: Any?, for setting: SettingReference) {
        set(value, for: setting)
    }

    func commitDeferredChanges() {}
}

/// A page of Settings. Each host (the Settings window, the Edit Session panel, the classic window
/// in XIB mode) makes its own instance with init(), so a page may keep state for its views. Pages
/// are used on the main thread.
///
/// Lifecycle, in order:
/// - pageWillAppear when the page is about to be shown.
/// - commitPendingEdits before anything that would lose text being edited: leaving the page,
///   choosing another profile (while the context still reports the old one), or closing the
///   window.
/// - profileDidChange after a different profile is chosen.
/// - settingsDidChange when settings the page shows change for any reason (this page, another
///   page or window, the API, or a different profile being chosen).
/// - pageWillDisappear when the page is about to stop being shown, including when the window
///   closes. Tear down what pageWillAppear set up here.
protocol SettingsPage: AnyObject {
    /// A stable name, for navigation, deep links, search results and tests. Once shipped in a
    /// link it can't change.
    static var identifier: String { get }

    static var title: LocalizedStringResource { get }

    /// Whether the page edits global settings or the selected profile's.
    static var scope: SettingReference.Scope { get }

    /// Must be cheap and have no side effects (no observers, timers or model changes):
    /// validation and search make pages without showing them. Set things up in pageWillAppear.
    init()

    /// The page's settings. Must not make views or have side effects, and must return the same
    /// tree each time: search and other code call it without showing the page.
    func define() -> [SettingsNode]

    func pageWillAppear(context: PageContext)
    func pageWillDisappear(context: PageContext)

    /// Store edits in progress (text being typed, a token not yet ended).
    func commitPendingEdits(context: PageContext)

    /// A different profile is now being edited. Controls are updated without this; implement it
    /// only for work beyond that.
    func profileDidChange(context: PageContext)

    /// Settings changed. Controls are updated without this; implement it for content derived from
    /// settings, such as a warning or a custom view.
    func settingsDidChange(_ settings: Set<SettingReference>, context: PageContext)

    /// A search found something on this page that isn't a control the page's form shows (`key`
    /// is its identifier in the search index), looking for `query`. A page with a search of its
    /// own implements this.
    func revealSearchResult(key: String, query: String, context: PageContext)

    /// Search documents besides its nodes' (SettingsSearchIndex), for what isn't a node: rows in
    /// a table (Advanced) or a menu item outside the page (the Profiles list's).
    func additionalSearchDocuments(context: SettingsNodeContext) -> [SettingsSearchDocument]

    /// Whether the page is better the wider it is (a list with many columns), rather than a form
    /// that looks silly too wide. The Settings window remembers a width for each kind.
    static var prefersWideWindow: Bool { get }

    /// The key, in the classic window's search index, of what “Use Classic Settings” should show
    /// for this page, when none of its settings is a control the classic window can find by key
    /// (a table, for example). Nil to use the first of its settings the classic window has.
    static var classicSearchKey: String? { get }
}

extension SettingsPage {
    static var prefersWideWindow: Bool { false }
    static var classicSearchKey: String? { nil }
    func pageWillAppear(context: PageContext) {}
    func pageWillDisappear(context: PageContext) {}
    func commitPendingEdits(context: PageContext) {}
    func profileDidChange(context: PageContext) {}
    func settingsDidChange(_ settings: Set<SettingReference>, context: PageContext) {}
    func revealSearchResult(key: String, query: String, context: PageContext) {}
    func additionalSearchDocuments(context: SettingsNodeContext) -> [SettingsSearchDocument] { [] }
}

/// Where a page that hasn't been converted yet is in the classic Settings window, so the new
/// window can send the user there. Goes away with the classic window.
enum SettingsClassicLocation: Equatable {
    /// One of the classic window's top-level panes.
    enum Pane: Equatable {
        case general, appearance, profiles, keys, pointer, arrangements, advanced, shortcuts
    }

    /// The tab holding this setting (global or profile), found by key.
    case setting(String)
    /// A pane, for tabs with no settings to find them by.
    case pane(Pane)
    /// A place under Profiles, with this profile (by guid) chosen.
    indirect case inProfile(String, SettingsClassicLocation)
}

/// A place in the Settings navigation: a page, or a category of further places. It holds page
/// types, not instances, so every host makes its own pages.
struct SettingsCategory {
    enum Content {
        case page(SettingsPage.Type)
        case categories([SettingsCategory])
        /// A page still only in the classic window.
        case classic(SettingsClassicLocation)
    }

    var identifier: String
    var title: LocalizedStringResource
    var content: Content
    var icon: SFSymbol?
    /// Shown only when this holds, such as for a page that applies only to terminal profiles.
    var visibleCondition: SettingsCondition?
    /// Whether this place, or the places inside it, edit a profile chosen from a list (Profiles):
    /// a presenter shows that list alongside them. Profile pages may also appear outside such a
    /// category (the Edit Session panel edits one session's profile, with no list).
    var isProfileScoped = false
    /// Places next to each other in the same group are listed together; a gap separates groups
    /// (as System Settings separates its own), without another level of hierarchy.
    var sidebarGroup: Int?

    static func page(_ page: SettingsPage.Type, icon: SFSymbol? = nil) -> Self {
        Self(identifier: page.identifier, title: page.title, content: .page(page), icon: icon)
    }

    static func category(_ identifier: String, _ title: LocalizedStringResource, icon: SFSymbol? = nil,
                         profileScoped: Bool = false, _ children: [SettingsCategory]) -> Self {
        Self(identifier: identifier, title: title, content: .categories(children), icon: icon,
             isProfileScoped: profileScoped)
    }

    /// In a group of places the sidebar sets apart from the next with a gap.
    func sidebarGroup(_ group: Int) -> Self {
        var copy = self
        copy.sidebarGroup = group
        return copy
    }

    func visible(when condition: SettingsCondition) -> Self {
        var copy = self
        copy.visibleCondition = condition
        return copy
    }

    /// Where a page is: the categories above it, outermost first, and the page's own place.
    struct Location {
        var categories: [SettingsCategory]
        var place: SettingsCategory
        var page: SettingsPage.Type

        var places: [SettingsCategory] { categories + [place] }
        /// Identifiers from the outermost category to the page, for deep links.
        var identifierPath: [String] { places.map(\.identifier) }
        var titlePath: [LocalizedStringResource] { places.map(\.title) }
        var isProfileScoped: Bool { places.contains { $0.isProfileScoped } }
        var icon: SFSymbol? { place.icon }
        /// When the page is shown (and found by search): all of its places' conditions hold.
        var visibleCondition: SettingsCondition? {
            let conditions = places.compactMap(\.visibleCondition)
            return conditions.isEmpty ? nil : conditions.dropFirst().reduce(conditions[0], &&)
        }
    }

    /// Every page in or under this place, in order.
    var pages: [Location] {
        switch content {
        case .page(let page):
            return [Location(categories: [], place: self, page: page)]
        case .categories(let children):
            return children.flatMap { child in
                child.pages.map { Location(categories: [self] + $0.categories, place: $0.place, page: $0.page) }
            }
        case .classic:
            return []
        }
    }

    /// This place and every place under it.
    var allPlaces: [SettingsCategory] {
        switch content {
        case .page, .classic:
            return [self]
        case .categories(let children):
            return [self] + children.flatMap(\.allPlaces)
        }
    }
}

/// Checks pages and the navigation tree for problems.
enum SettingsPageValidation {
    /// The prefix every localized string on a page must have (docs/settings-rewrite.md,
    /// “Strings”).
    static let keyPrefix = "Settings."

    /// Problems with a navigation tree: duplicate identifiers, global pages in a profile-scoped
    /// category, category and placeholder titles with the wrong keys, empty categories, and the
    /// problems of each page.
    /// `context`, if given, is used to build lazy popup items so their strings are checked too.
    static func problems(in tree: [SettingsCategory], context: SettingsNodeContext? = nil) -> [String] {
        var problems = [String]()
        var seen = Set<String>()
        for place in tree.flatMap(\.allPlaces) where !seen.insert(place.identifier).inserted {
            problems.append("\(place.identifier): used by more than one place")
        }
        for place in tree.flatMap(\.allPlaces) {
            // A page's title is checked with the page.
            if case .page = place.content {
                continue
            }
            if let problem = keyProblem(place.title, owner: place.identifier) {
                problems.append(problem)
            }
            if case .categories(let children) = place.content, children.isEmpty {
                problems.append("\(place.identifier): a category with nothing in it")
            }
        }
        var checked = Set<ObjectIdentifier>()
        var nodeOwners = [String: String]()
        for location in tree.flatMap(\.pages) {
            if location.isProfileScoped, location.page.scope != .profile {
                problems.append("\(location.page.identifier): a global page in a profile-scoped category")
            }
            guard checked.insert(ObjectIdentifier(location.page)).inserted else {
                continue
            }
            problems += self.problems(in: location.page, context: context)
            for id in Set(nodeIdentifiers(in: location.page.init().define())) {
                if let other = nodeOwners[id] {
                    problems.append("\(location.page.identifier): node identifier \(id) is also used by \(other)")
                } else {
                    nodeOwners[id] = location.page.identifier
                }
            }
        }
        return problems
    }

    /// Node identifiers and synthetic binding identifiers, which reveal(nodeIdentifier:) and deep
    /// links find nodes by.
    private static func nodeIdentifiers(in nodes: [SettingsNode]) -> [String] {
        var result = [String]()
        nodes.walk { visit in
            if let id = visit.node.identifier {
                result.append(id)
            }
            if case .synthetic(let id, _, _)? = visit.node.binding, id != visit.node.identifier {
                result.append(id)
            }
        }
        return result
    }

    /// validate()'s problems, localized strings whose keys don't start with keyPrefix (such as a
    /// bare literal, whose key is its English text), and a define() that returns different trees.
    static func problems(in page: SettingsPage.Type, context: SettingsNodeContext? = nil) -> [String] {
        let id = page.identifier
        let instance = page.init()
        let nodes = instance.define()
        var problems = nodes.validate().map { "\(id): \($0)" }
        if summary(of: nodes) != summary(of: instance.define()) {
            problems.append("\(id): define() returned a different tree the second time")
        }
        var seen = Set<String>()
        for nodeID in nodeIdentifiers(in: nodes) where !seen.insert(nodeID).inserted {
            problems.append("\(id): node identifier \(nodeID) is used more than once")
        }
        let resources = [page.title] + localizedResources(in: nodes, context: context)
        problems += resources.compactMap { keyProblem($0, owner: id) }
        return problems
    }

    private static func keyProblem(_ resource: LocalizedStringResource, owner: String) -> String? {
        guard !resource.key.hasPrefix(keyPrefix) else {
            return nil
        }
        return "\(owner): the string “\(resource.key)” needs a key starting with \(keyPrefix)"
    }

    /// Enough of a tree to tell whether define() returned the same one: each node's place, kind,
    /// name, fixed items, conditions and help.
    private static func summary(of nodes: [SettingsNode]) -> [String] {
        var result = [String]()
        nodes.walk { visit in
            let node = visit.node
            let name = node.binding?.identifier ?? node.identifier ?? visit.title?.string ?? ""
            let kind = String(describing: node.kind).prefix { $0 != "(" }
            var items = ""
            switch node.kind {
            case .popup(_, .fixed(let fixed), _, _), .comboBox(_, .fixed(let fixed)):
                items = fixed.map { String(describing: $0.kind) }.joined(separator: ", ")
            default:
                break
            }
            var help = ""
            if case .text(let text)? = node.help?.content {
                help = text.key
            }
            let fields = [kind.description, name, items, visit.enabledCondition?.description ?? "",
                          visit.visibleCondition?.description ?? "", help]
            result.append((visit.path.map(\.string) + fields).joined(separator: " › "))
        }
        return result
    }

    /// Every localized string in the tree: titles, labels, help, placeholders, tooltips, display
    /// names, disabled reasons, and popup items and combo box suggestions (lazy ones only when
    /// `context` is given to build them).
    static func localizedResources(in nodes: [SettingsNode],
                                   context: SettingsNodeContext? = nil) -> [LocalizedStringResource] {
        var result = [LocalizedStringResource]()
        func add(_ text: SettingsText?) {
            if case .localized(let resource)? = text {
                result.append(resource)
            }
        }
        func add(_ items: SettingsPopupItems) {
            let built: [SettingsPopupItem]
            switch items {
            case .fixed(let fixed):
                built = fixed
            case .lazy(_, let build):
                guard let context else {
                    return
                }
                built = build(context)
            }
            for item in built {
                switch item.kind {
                case .value(let title, _), .action(let title, _):
                    add(title)
                case .separator:
                    break
                }
            }
        }
        nodes.walk { visit in
            let node = visit.node
            switch node.kind {
            case .section(let title, _):
                add(title)
            case .row(let label, _):
                add(label)
            case .checkbox(let title, _, _), .button(let title, _), .popover(let title, _), .sheet(let title, _):
                add(title)
            case .label(let text):
                add(text)
            case .textField(_, _, let placeholder):
                add(placeholder)
            case .popup(_, let items, _, _), .comboBox(_, let items):
                add(items)
            case .group, .slider, .tokenField, .colorWell, .custom:
                break
            }
            add(node.displayName)
            add(node.toolTip)
            if case .text(let help)? = node.help?.content {
                result.append(help)
            }
            for condition in node.enabledConditions {
                if let reason = condition.reason {
                    result.append(reason)
                }
            }
        }
        return result
    }
}
