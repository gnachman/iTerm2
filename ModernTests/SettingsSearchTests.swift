//
//  SettingsSearchTests.swift
//  ModernTests
//
//  Search in the new Settings window: finding the classic window's search documents in the
//  navigation (ClassicSettingsSearch), and the sidebar's results.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsSearchTests: XCTestCase {
    // MARK: - Finding documents in the navigation

    /// Every setting the classic window can find has a page or placeholder in the new window, and
    /// it's the one for the tab the setting is on (not just its pane).
    func testEveryClassicDocumentHasAPlace() {
        let model = SettingsTestPanel.makeProfileModel()
        SettingsTestPanel.withPanel(profileModel: model) { panel in
            let search = ClassicSettingsSearch(tree: SettingsNavigation.tree, panel: { panel })
            let documents = panel.allSearchDocuments()
            XCTAssertGreaterThan(documents.count, 500)
            var missing = [String]()
            var notOnTheirTab = [String]()
            for document in documents {
                guard let result = search.result(for: document, in: panel) else {
                    missing.append("\(document.ownerIdentifier): \(document.displayName) (\(document.identifier))")
                    continue
                }
                XCTAssertTrue(Self.isPageOrPlaceholder(result.identifierPath),
                              "\(document.displayName) goes to \(result.identifierPath)")
                guard result.bindingIdentifier == nil,
                      let ownerPath = ClassicSettingsSearch.ownerPlaces[document.ownerIdentifier],
                      let viewController = panel.viewController(forDocumentOwnerIdentifier: document.ownerIdentifier) as? iTermPreferencesBaseViewController else {
                    continue
                }
                // Each tab it's in matched a place's title.
                let labels = ClassicSettingsSearch.tabLabels(toDocument: document, in: viewController)
                if labels == nil {
                    // Some controls are in popovers, outside the pane's views. That's fine where
                    // the pane is one page.
                    if !Self.isPageOrPlaceholder(ownerPath) {
                        notOnTheirTab.append("\(document.displayName): control not found")
                    }
                } else if let labels,
                          case let (placePath, placeLabels) = ClassicSettingsSearch.movedPlace(owner: document.ownerIdentifier, tabLabels: labels) ?? (ownerPath, labels),
                          result.identifierPath.count < placePath.count + placeLabels.count {
                    notOnTheirTab.append("\(document.displayName): tabs \(labels) → \(result.identifierPath)")
                }
            }
            XCTAssertEqual(missing, [])
            XCTAssertEqual(notOnTheirTab, [])
        }
    }

    func testDocumentsGoToTheirPlaces() throws {
        let model = SettingsTestPanel.makeProfileModel()
        let failure: Error? = SettingsTestPanel.withPanel(profileModel: model) { panel in
          do {
            let search = ClassicSettingsSearch(tree: SettingsNavigation.tree, panel: { panel })
            let documents = panel.allSearchDocuments()
            func result(_ identifier: String) throws -> SettingsSearchResult {
                let document = try XCTUnwrap(documents.first { $0.identifier == identifier }, identifier)
                return try XCTUnwrap(search.result(for: document, in: panel), identifier)
            }
            func resultNamed(_ displayName: String) throws -> SettingsSearchResult {
                let document = try XCTUnwrap(documents.first { $0.displayName == displayName }, displayName)
                return try XCTUnwrap(search.result(for: document, in: panel), displayName)
            }
            // A page found by its tab.
            XCTAssertEqual(try result("OpenArrangementAtStartup").identifierPath, ["general", "general.startup"])
            XCTAssertEqual(try result("AI Safety Check").identifierPath, ["ai", "ai.general"])
            // A converted page, with what its form knows the setting by.
            let converted = try result(GlobalKey<Bool>.commandSelection.name)
            XCTAssertEqual(converted.identifierPath, ["pointer", PointerGeneralPage.identifier])
            XCTAssertEqual(converted.bindingIdentifier, GlobalKey<Bool>.commandSelection.name)
            // Something without a setting, found by its view.
            XCTAssertEqual(try resultNamed("Profile key bindings").identifierPath,
                           ["profiles", ProfilesKeyBindingsPage.identifier])
            XCTAssertEqual(try result("Advanced Preferences").identifierPath, ["advanced"])
            // The classic Shortcuts pane's tabs, which are top-level places.
            XCTAssertEqual(try result(kPreferenceKeyActions).identifierPath, ["actions"])
            XCTAssertEqual(try result(kPreferenceKeySnippets).identifierPath, ["snippets"])
            return nil
          } catch {
            return error
          }
        }
        if let failure {
            throw failure
        }
    }

    /// A place under Profiles is found in the classic window by a setting every profile type it's
    /// listed for has. Otherwise the classic window switches to another profile to show it.
    func testProfilePlaceholdersAreFoundForTheirProfileTypes() {
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            let documents = panel.allSearchDocuments()
            for place in SettingsNavigation.tree.flatMap(\.allPlaces) {
                guard place.identifier.hasPrefix("profiles."), case .classic(.setting(let key)) = place.content else {
                    continue
                }
                let browserToo = place.visibleCondition?.evaluate(in: BrowserProfile()) ?? true
                guard let document = documents.first(where: { $0.identifier == key }) else {
                    XCTFail("\(place.identifier): no classic setting \(key)")
                    continue
                }
                let needed: ProfileType = browserToo ? .all : .terminal
                XCTAssertEqual(document.profileTypes.intersection(needed), needed,
                               "\(place.identifier): \(key) isn't for every profile type the place is listed for")
            }
        }
    }

    private struct BrowserProfile: SettingsConditionContext {
        func value(of setting: SettingReference) -> Any? { nil }
        func storedValue(of setting: SettingReference) -> Any? { nil }
        func isTrue(_ state: SettingsStateID) -> Bool { false }
        var profileType: ProfileType? { .browser }
        var isEditingCurrentSession: Bool { false }
        var isEditingTmuxSession: Bool { false }
    }

    /// Advanced settings are one document each, all with the same name: they're one result.
    func testResultsAreSearchedAndDeduplicated() {
        let model = SettingsTestPanel.makeProfileModel()
        SettingsTestPanel.withPanel(profileModel: model) { panel in
            let search = ClassicSettingsSearch(tree: SettingsNavigation.tree, panel: { panel })
            let focus = search.results(for: "focus follows mouse")
            XCTAssertTrue(focus.contains { $0.bindingIdentifier == GlobalKey<Bool>.focusFollowsMouse.name },
                          "\(focus)")
            // Many advanced settings mention tmux.
            let advanced = search.results(for: "tmux").filter { $0.key == "Advanced Preferences" }
            XCTAssertEqual(advanced.count, 1)
            XCTAssertEqual(search.results(for: "zzzqqqxxx"), [])
        }
    }

    /// Documents for controls without a key get new identifiers when a panel loads, so a new
    /// panel's search must use its own documents, not those of the panel that searched first.
    func testANewPanelSearchesItsOwnDocuments() throws {
        let query = "profile key bindings"
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            _ = panel.searchDocuments(matchingQuery: query, allowedProfileTypes: .all)
        }
        let found: Bool = SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            guard let document = panel.searchDocuments(matchingQuery: query, allowedProfileTypes: .all)
                    .first(where: { $0.displayName == "Profile key bindings" }),
                  let viewController = panel.viewController(forDocumentOwnerIdentifier: document.ownerIdentifier) as? iTermPreferencesBaseViewController else {
                return false
            }
            return viewController.viewForSearchDocument(withIdentifier: document.identifier) != nil
        }
        XCTAssertTrue(found)
    }

    /// Results are placed by matching tab labels to place titles, so in every language the
    /// places' titles must be the tabs' labels.
    func testPlaceTitlesAreTheClassicTabLabelsInEveryLanguage() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let xib = try XMLDocument(contentsOf: root.appendingPathComponent("sources/Settings/Base.lproj/PreferencePanel.xib"))
        let tabItems = try xib.nodes(forXPath: "//tabViewItem").compactMap { $0 as? XMLElement }
        func catalog(_ path: String) throws -> [String: Any] {
            let data = try Data(contentsOf: root.appendingPathComponent(path))
            let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            return try XCTUnwrap(json["strings"] as? [String: Any])
        }
        func value(_ entry: Any?, _ language: String) -> String? {
            let localizations = (entry as? [String: Any])?["localizations"] as? [String: Any]
            let unit = (localizations?[language] as? [String: Any])?["stringUnit"] as? [String: Any]
            return unit?["value"] as? String
        }
        let xibStrings = try catalog("sources/Settings/mul.lproj/PreferencePanel.xcstrings")
        let strings = try catalog("xcstrings/Localizable.xcstrings")
        // Tab labels by English label: the label in each language.
        var labels = [String: [[String: String]]]()
        for item in tabItems {
            guard let id = item.attribute(forName: "id")?.stringValue,
                  let english = item.attribute(forName: "label")?.stringValue,
                  let entry = xibStrings[id + ".label"] as? [String: Any],
                  let localizations = entry["localizations"] as? [String: Any] else {
                continue
            }
            var byLanguage = ["en": english]
            for language in localizations.keys {
                byLanguage[language] = value(entry, language)
            }
            labels[english, default: []].append(byLanguage)
        }
        // Places below the top level are matched by title (the top level is placed by pane).
        // Places split out of the classic Advanced tab have no classic tab of their own.
        let newPlaces: Set<String> = [ProfilesAutomaticSwitchingPage.identifier, ProfilesTriggersPage.identifier,
                                      ProfilesSemanticHistoryPage.identifier, ProfilesSmartSelectionPage.identifier,
                                      ProfilesUIElementsPage.identifier, ProfilesLogsPage.identifier,
                                      ProfilesModifierKeysPage.identifier, ProfilesKeyReportingPage.identifier,
                                      ProfilesBackgroundPage.identifier, ProfilesCursorPage.identifier,
                                      ProfilesWindowPage.identifier, GeneralPerformancePage.identifier,
                                      GeneralPythonAPIPage.identifier]
        var mismatches = [String]()
        func check(_ places: [SettingsCategory], depth: Int) {
            for place in places {
                if depth > 0, !newPlaces.contains(place.identifier) {
                    let key = String(describing: place.title.key)
                    let entry = strings[key]
                    let english = value(entry, "en") ?? String(localized: place.title)
                    let tabs = labels[english] ?? []
                    if tabs.isEmpty {
                        mismatches.append("\(key): no tab labeled \(english)")
                    }
                    let languages = ((entry as? [String: Any])?["localizations"] as? [String: Any])?.keys.sorted() ?? []
                    for language in languages where language != "en" {
                        guard let title = value(entry, language) else {
                            continue
                        }
                        if !tabs.contains(where: { $0[language] == title }) {
                            mismatches.append("\(key) [\(language)]: \(title) isn't a tab label")
                        }
                    }
                }
                if case .categories(let children) = place.content {
                    check(children, depth: depth + 1)
                }
            }
        }
        check(SettingsNavigation.tree, depth: 0)
        XCTAssertEqual(mismatches, [])
    }

    // MARK: - The sidebar's results

    private final class FakeSearch: SettingsSearching {
        var results: [SettingsSearchResult]
        var queries = [String]()

        init(_ results: [SettingsSearchResult]) {
            self.results = results
        }

        func results(for query: String) -> [SettingsSearchResult] {
            queries.append(query)
            return results
        }
    }

    private let pageResult = SettingsSearchResult(title: "Focus follows mouse",
                                                  identifierPath: ["pointer", PointerGeneralPage.identifier],
                                                  key: GlobalKey<Bool>.focusFollowsMouse.name,
                                                  bindingIdentifier: GlobalKey<Bool>.focusFollowsMouse.name)
    // A page that's still classic.
    // Every page is in the new window now, so a classic page of the tests' own.
    private let classicResult = SettingsSearchResult(title: "Use AI to check safety of commands",
                                                     identifierPath: ["test.classic"],
                                                     key: "AI Safety Check")
    private let classicPlace = SettingsCategory(identifier: "test.classic",
                                                title: LocalizedStringResource(stringLiteral: "Classic Test"),
                                                content: .classic(.setting("AI Safety Check")),
                                                icon: nil)

    private func makeController(_ search: FakeSearch) -> SettingsWindowController {
        let controller = SettingsWindowController(tree: SettingsNavigation.tree + [classicPlace], persistent: false, search: search)
        controller.select(identifierPath: ["appearance", "appearance.tabs"])
        return controller
    }

    func testTypingShowsResultsInPlaceOfTheNavigation() {
        let search = FakeSearch([pageResult, classicResult])
        let controller = makeController(search)
        let sidebar = controller.sidebar
        var announcements = [String]()
        sidebar.results.announce = { announcements.append($0) }
        XCTAssertTrue(sidebar.results.view.isHidden)

        sidebar.setQuery("  focus ")
        XCTAssertEqual(search.queries, ["focus"])
        XCTAssertFalse(sidebar.results.view.isHidden)
        XCTAssertEqual(sidebar.results.results, [pageResult, classicResult])
        XCTAssertFalse(sidebar.results.isShowingNoResults)
        XCTAssertEqual(sidebar.results.path(of: pageResult), "Pointer › General")
        XCTAssertEqual(sidebar.results.path(of: classicResult), "Classic Test")
        // Nothing is chosen until the user chooses.
        XCTAssertEqual(controller.selectedPlace?.identifier, "appearance.tabs")

        XCTAssertEqual(announcements, [])

        search.results = []
        sidebar.setQuery("zzz")
        XCTAssertTrue(sidebar.results.isShowingNoResults)
        // VoiceOver hears that nothing was found, once.
        sidebar.setQuery("zzzz")
        XCTAssertEqual(announcements, ["No Results"])

        // Whitespace isn't a query. Clearing says nothing.
        sidebar.setQuery("   ")
        XCTAssertTrue(sidebar.results.view.isHidden)
        XCTAssertFalse(sidebar.results.isShowingNoResults)
        XCTAssertEqual(announcements, ["No Results"])
        // Finding nothing again is announced again.
        sidebar.setQuery("zzz")
        XCTAssertEqual(announcements, ["No Results", "No Results"])
        XCTAssertEqual(search.queries, ["focus", "zzz", "zzzz", "zzz"])
    }

    func testChoosingAPageResultShowsAndHighlightsIt() throws {
        let controller = makeController(FakeSearch([pageResult, classicResult]))
        controller.sidebar.setQuery("focus")
        controller.sidebar.results.choose(row: 0)
        XCTAssertEqual(controller.selectedPlace?.identifier, PointerGeneralPage.identifier)
        XCTAssertEqual(controller.window?.subtitle, "Pointer › General")
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let row = try XCTUnwrap(page.highlightedRow)
        let control = try XCTUnwrap(page.form?.control(forNodeIdentifier: GlobalKey<Bool>.focusFollowsMouse.name))
        XCTAssertTrue(control.isDescendant(of: row))
        XCTAssertTrue(row.subviews.contains { $0 is SettingsHighlightView })
        // The results stay up to choose another.
        XCTAssertFalse(controller.sidebar.results.view.isHidden)
    }

    func testChoosingAClassicResultOpensTheClassicWindowToIt() throws {
        let controller = makeController(FakeSearch([pageResult, classicResult]))
        var opened = [SettingsClassicLocation]()
        controller.openClassic = { opened.append($0) }
        controller.sidebar.setQuery("safety")
        controller.sidebar.results.choose(row: 1)
        XCTAssertEqual(controller.selectedPlace?.identifier, "test.classic")
        let placeholder = try XCTUnwrap(controller.content.shown as? SettingsPlaceholderViewController)
        _ = placeholder.view
        placeholder.button?.performClick(nil)
        XCTAssertEqual(opened, [.setting("AI Safety Check")])
    }

    /// Clearing the search shows the navigation where the page chosen is.
    func testClearingTheSearchReturnsToTheNavigationAtThePageShown() {
        let controller = makeController(FakeSearch([pageResult, classicResult]))
        let sidebar = controller.sidebar
        sidebar.setQuery("focus")
        sidebar.results.choose(row: 1)
        sidebar.setQuery("")
        XCTAssertTrue(sidebar.results.view.isHidden)
        XCTAssertEqual(sidebar.selectedPath, ["test.classic"])
        XCTAssertTrue(sidebar.rows.contains("test.classic"))
        XCTAssertEqual(controller.selectedPlace?.identifier, "test.classic")
    }

    func testReturnInTheSearchFieldChoosesTheFirstResult() {
        let controller = makeController(FakeSearch([pageResult, classicResult]))
        let sidebar = controller.sidebar
        sidebar.setQuery("focus")
        XCTAssertTrue(sidebar.control(sidebar.searchField, textView: NSTextView(),
                                      doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(controller.selectedPlace?.identifier, PointerGeneralPage.identifier)
        // With no query, the field's keys are its own.
        sidebar.setQuery("")
        XCTAssertFalse(sidebar.control(sidebar.searchField, textView: NSTextView(),
                                       doCommandBy: #selector(NSResponder.insertNewline(_:))))
    }

    func testFindFocusesTheSearchField() throws {
        let controller = makeController(FakeSearch([]))
        let window = try XCTUnwrap(controller.window)
        controller.performFindPanelAction(nil)
        let editor = try XCTUnwrap(window.firstResponder as? NSText)
        XCTAssertTrue(editor.delegate === controller.sidebar.searchField)
        let item = NSMenuItem(title: "Find", action: #selector(SettingsWindowController.performFindPanelAction(_:)), keyEquivalent: "")
        item.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        XCTAssertTrue(controller.validateMenuItem(item))
    }

    /// Results in places the chosen profile doesn't have aren't listed.
    func testResultsInHiddenPlacesAreDropped() {
        let hidden = SettingsSearchResult(title: "Hidden", identifierPath: ["a", "a.hidden"], key: "H")
        let shown = SettingsSearchResult(title: "Shown", identifierPath: ["a", "a.shown"], key: "S")
        let tree: [SettingsCategory] = [
            .category("a", "Settings.Test.A", [
                SettingsCategory(identifier: "a.hidden", title: "Settings.Test.Hidden", content: .classic(.setting("H")))
                    .visible(when: .profileType(.browser)),
                SettingsCategory(identifier: "a.shown", title: "Settings.Test.Shown", content: .classic(.setting("S"))),
            ]),
        ]
        let controller = SettingsWindowController(tree: tree, persistent: false, search: FakeSearch([hidden, shown]),
                                                  profileModel: SettingsTestPanel.makeProfileModel())
        controller.sidebar.setQuery("x")
        XCTAssertEqual(controller.sidebar.results.results, [shown])
    }

    func testChoosingTheSameResultAgainHighlightsItAgain() throws {
        let controller = makeController(FakeSearch([pageResult, classicResult]))
        controller.sidebar.setQuery("focus")
        controller.sidebar.results.choose(row: 0)
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let first = try XCTUnwrap(page.highlightedRow?.subviews.first { $0 is SettingsHighlightView })
        controller.sidebar.results.choose(row: 0)
        let second = try XCTUnwrap(page.highlightedRow?.subviews.first { $0 is SettingsHighlightView })
        XCTAssertFalse(first === second)
        XCTAssertNil(first.superview)
    }

    func testEscapeInTheResultsReturnsToTheSearchFieldAndClearingLeavesThem() throws {
        let controller = makeController(FakeSearch([pageResult, classicResult]))
        let window = try XCTUnwrap(controller.window)
        let sidebar = controller.sidebar
        controller.performFindPanelAction(nil)
        sidebar.setQuery("focus")
        sidebar.results.focusFirst()
        XCTAssertTrue(sidebar.results.hasKeyboardFocus)
        window.firstResponder?.cancelOperation(nil)
        XCTAssertTrue((window.firstResponder as? NSText)?.delegate === sidebar.searchField)

        // Clearing the query while the list has focus moves focus to the navigation.
        sidebar.results.focusFirst()
        sidebar.setQuery("")
        XCTAssertFalse(sidebar.results.hasKeyboardFocus)
        XCTAssertTrue(window.firstResponder is NSTableView)
    }

    /// Only Find itself focuses the field; other find actions (Use Selection for Find) don't apply.
    func testOnlyFindFocusesTheSearchField() throws {
        let controller = makeController(FakeSearch([]))
        let other = NSMenuItem(title: "Use Selection for Find",
                               action: #selector(SettingsWindowController.performFindPanelAction(_:)), keyEquivalent: "")
        other.tag = Int(NSFindPanelAction.setFindString.rawValue)
        XCTAssertFalse(controller.validateMenuItem(other))
    }

    /// While a text field is being edited, its field editor leaves Find to the window.
    func testFindWorksWhileEditingATextField() throws {
        let controller = makeController(FakeSearch([]))
        let window = try XCTUnwrap(controller.window)
        let field = NSTextField(string: "")
        window.contentView?.addSubview(field)
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(window.firstResponder as? SettingsFieldEditor)
        XCTAssertTrue(editor.delegate === field)
        let find = NSMenuItem(title: "Find", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "")
        find.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        XCTAssertTrue(editor.validateMenuItem(find))
        editor.performFindPanelAction(find)
        XCTAssertTrue((window.firstResponder as? NSText)?.delegate === controller.sidebar.searchField)
    }

    private static func isPageOrPlaceholder(_ identifierPath: [String]) -> Bool {
        var level = SettingsNavigation.tree
        var place: SettingsCategory?
        for identifier in identifierPath {
            guard let next = level.first(where: { $0.identifier == identifier }) else {
                return false
            }
            place = next
            if case .categories(let children) = next.content {
                level = children
            } else {
                level = []
            }
        }
        guard let place else {
            return false
        }
        if case .categories = place.content {
            return false
        }
        return true
    }
}
