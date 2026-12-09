//
//  SettingsSearchTests.swift
//  ModernTests
//
//  Search in the new Settings window: finding settings in the pages (PagesSettingsSearch), and
//  the sidebar's results.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsSearchTests: XCTestCase {
    // MARK: - Finding settings in the pages

    /// What a search finds, by identifier.
    private func result(_ search: PagesSettingsSearch, _ query: String, key: String,
                        file: StaticString = #filePath, line: UInt = #line) throws -> SettingsSearchResult {
        let results = search.results(for: query)
        return try XCTUnwrap(results.first { $0.key == key }, "\(key) not among \(results.map(\.key))", file: file, line: line)
    }

    func testDocumentsGoToTheirPlaces() throws {
        let search = PagesSettingsSearch(tree: SettingsNavigation.tree, profileTypes: { .all })
        // A synthetic control, by its id.
        let startup = try result(search, "window restoration policy", key: "general.startup.policy")
        XCTAssertEqual(startup.identifierPath, ["general", GeneralStartupPage.identifier])
        XCTAssertEqual(startup.bindingIdentifier, "general.startup.policy")
        // A setting, with what its form knows it by.
        let converted = try result(search, "opens filename", key: GlobalKey<Bool>.commandSelection.name)
        XCTAssertEqual(converted.identifierPath, ["pointer", PointerGeneralPage.identifier])
        XCTAssertEqual(converted.bindingIdentifier, GlobalKey<Bool>.commandSelection.name)
        // A hosted editor, found by what the classic window called it.
        XCTAssertEqual(try result(search, "profile key bindings", key: "profiles.keyBindings.editor").identifierPath,
                       ["profiles", ProfilesKeyBindingsPage.identifier])
        XCTAssertEqual(try result(search, "global key bindings", key: "keys.keyBindings.editor").identifierPath,
                       ["keys", KeysKeyBindingsPage.identifier])
        // Advanced's settings are found as the page, which searches them itself.
        let advanced = try result(search, "tmux", key: AdvancedPage.searchIdentifier)
        XCTAssertEqual(advanced.identifierPath, [AdvancedPage.identifier])
        XCTAssertNil(advanced.bindingIdentifier)
        // Top-level places.
        XCTAssertEqual(try result(search, "actions", key: "actions.editor").identifierPath, [ActionsPage.identifier])
        XCTAssertEqual(try result(search, "snippets", key: "snippets.editor").identifierPath, [SnippetsPage.identifier])
        // Something that isn't on a page: the Profiles list's menu item.
        let bonjour = try result(search, "bonjour", key: kPreferenceKeyAddBonjourHostsToProfiles)
        XCTAssertEqual(bonjour.bindingIdentifier, SettingsProfileListViewController.bonjourSearchIdentifier)
        // A classic name that differs from the new one finds the setting.
        XCTAssertEqual(try result(search, "window width in pixels", key: "Width in Points").identifierPath,
                       ["profiles", ProfilesWindowPage.identifier])
    }

    /// When the Sounds folders' scan finds sounds, the index is made again (the bell sound is
    /// found by their names), and says so, so a search being shown runs again.
    func testIndexIsMadeAgainWhenTheInstalledSoundsChange() {
        let search = PagesSettingsSearch(tree: SettingsNavigation.tree, profileTypes: { .all })
        _ = search.results(for: "bell")
        _ = search.results(for: "sound")
        XCTAssertEqual(search.indexBuildCount, 1)
        let announced = expectation(forNotification: .settingsSearchIndexDidChange, object: search)
        NotificationCenter.default.post(name: iTermBellSound.installedSoundsDidChangeNotification, object: nil)
        wait(for: [announced], timeout: 0)
        _ = search.results(for: "bell")
        XCTAssertEqual(search.indexBuildCount, 2)
    }

    private final class CountingSearch: SettingsSearching {
        var queries = [String]()
        func results(for query: String) -> [SettingsSearchResult] {
            queries.append(query)
            return []
        }
    }

    /// The sidebar runs the search it shows again when its index changes, and not when it isn't
    /// searching.
    func testSidebarSearchesAgainWhenTheIndexChanges() {
        let sidebar = SettingsSidebarViewController(tree: SettingsNavigation.tree)
        let search = CountingSearch()
        sidebar.search = search
        sidebar.setQuery("basso")
        XCTAssertEqual(search.queries, ["basso"])
        NotificationCenter.default.post(name: .settingsSearchIndexDidChange, object: search)
        XCTAssertEqual(search.queries, ["basso", "basso"])
        sidebar.setQuery("")
        NotificationCenter.default.post(name: .settingsSearchIndexDidChange, object: search)
        XCTAssertEqual(search.queries, ["basso", "basso"])
    }

    /// A control shown only while editing a session (Profiles › Session's snippets filter) isn't
    /// in Settings' index, where the search engine could pick it over the shown one (one per
    /// identifier); it is in Edit Session's.
    func testSettingsLeavesOutControlsShownOnlyInEditSession() {
        let key = "Snippets Filter"
        let settings = SettingsSearchIndex.entries(in: SettingsNavigation.tree).filter { $0.document.identifier == key }
        XCTAssertEqual(settings.map { $0.location.identifierPath }, [["profiles", "profiles.general"]])
        let editSession = SettingsSearchIndex.entries(in: SettingsNavigation.editSessionTree, editingSession: true)
            .filter { $0.document.identifier == key }
        XCTAssertEqual(editSession.map { $0.location.identifierPath }, [[ProfilesSessionPage.identifier]])
    }

    /// Settings shown only for some types of profile are found only for them.
    func testOnlyTheProfileTypesSettingsAreFound() throws {
        var types = ProfileType.terminal
        let search = PagesSettingsSearch(tree: SettingsNavigation.tree, profileTypes: { types })
        func found(_ query: String, on page: String) -> Bool {
            search.results(for: query).contains { $0.identifierPath.last == page }
        }
        XCTAssertFalse(found("page zoom", on: ProfilesWebPage.identifier))
        XCTAssertTrue(found("cursor blink", on: ProfilesCursorPage.identifier), "\(search.results(for: "cursor blink"))")
        types = .browser
        XCTAssertTrue(found("page zoom", on: ProfilesWebPage.identifier))
        XCTAssertFalse(found("cursor blink", on: ProfilesCursorPage.identifier))
    }

    /// Advanced settings are one document each, all with the same name: they're one result.
    func testResultsAreSearchedAndDeduplicated() {
        let search = PagesSettingsSearch(tree: SettingsNavigation.tree, profileTypes: { .all })
        let focus = search.results(for: "focus follows mouse")
        XCTAssertTrue(focus.contains { $0.bindingIdentifier == GlobalKey<Bool>.focusFollowsMouse.name },
                      "\(focus)")
        // Many advanced settings mention tmux.
        let advanced = search.results(for: "tmux").filter { $0.key == AdvancedPage.searchIdentifier }
        XCTAssertEqual(advanced.count, 1)
        XCTAssertEqual(search.results(for: "zzzqqqxxx"), [])
    }

    /// Searching doesn't use the classic window: the new window's search code doesn't name it.
    func testSearchDoesNotUseTheClassicWindow() throws {
        let window = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("sources/Settings/Window")
        for name in ["SettingsSearch.swift", "SettingsSearchIndex.swift"] {
            let text = try String(contentsOf: window.appendingPathComponent(name), encoding: .utf8)
            XCTAssertFalse(text.contains("PreferencePanel"), name)
        }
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
