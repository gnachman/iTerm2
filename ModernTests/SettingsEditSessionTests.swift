//
//  SettingsEditSessionTests.swift
//  ModernTests
//
//  The new Edit Session window (docs/settings-rewrite.md, DECIDED 2026-12-01): Profiles' places
//  at the top level with the session's own General page, one profile edited with no list, and
//  search and placeholders that go to the classic Edit Session panel.
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsEditSessionTests: XCTestCase, iTermObject {
    func objectMethodRegistry() -> iTermBuiltInFunctions? { nil }
    func objectScope() -> iTermVariableScope? { nil }

    private let browserGuid = "SettingsEditSessionTests.browser"
    private let terminalGuid = "SettingsEditSessionTests.terminal"

    /// A model of its own, standing in for the sessions' profiles.
    private func makeModel() -> ProfileModel {
        let model = ProfileModel(name: "SettingsEditSessionTests")!
        model.addBookmark([KEY_GUID: terminalGuid, KEY_NAME: "Terminal"])
        model.addBookmark([KEY_GUID: browserGuid, KEY_NAME: "Browser",
                           KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeBrowserValue])
        return model
    }

    private final class StubSearch: SettingsSearching {
        var results = [SettingsSearchResult]()
        func results(for query: String) -> [SettingsSearchResult] { results }
    }

    private func makeController(_ model: ProfileModel) -> SettingsWindowController {
        SettingsWindowController(tree: SettingsNavigation.editSessionTree, kind: .editSession,
                                 persistent: false, search: StubSearch(), profileModel: model)
    }

    /// Edit Session with a placeholder: every page it shows is converted, so it's made up.
    private func makeControllerWithPlaceholder(_ model: ProfileModel) -> SettingsWindowController {
        // As SettingsNavigation.editSessionTree marks its places.
        let tree: [SettingsCategory] = [
            .page(EditSessionGeneralPage.self),
            SettingsCategory(identifier: "profiles.placeholder", title: "Placeholder",
                             content: .classic(.pane(.profiles)), icon: .gearshape),
        ].map { place in
            var copy = place
            copy.isProfileScoped = true
            copy.icon = copy.icon ?? .gearshape
            return copy
        }
        return SettingsWindowController(tree: tree, kind: .editSession, persistent: false,
                                        search: StubSearch(), profileModel: model)
    }

    private func profilePlaces() throws -> [SettingsCategory] {
        let profiles = try XCTUnwrap(SettingsNavigation.tree.first { $0.identifier == "profiles" })
        guard case .categories(let places) = profiles.content else {
            XCTFail("Profiles has no places")
            return []
        }
        return places
    }

    /// The window opens tall enough for the General page, with room to spare for its rows that
    /// can grow (the message offering a taller tab bar in place of Subtitle).
    func testGeneralPageFitsTheDefaultHeight() throws {
        let controller = makeController(makeModel())
        let window = try XCTUnwrap(controller.window)
        controller.edit(profileGuid: terminalGuid, selectGeneral: true)
        window.contentView?.layoutSubtreeIfNeeded()
        let scrollView = try XCTUnwrap(controller.content.shown?.view as? NSScrollView)
        let document = try XCTUnwrap(scrollView.documentView)
        XCTAssertLessThanOrEqual(document.frame.height + 20, scrollView.contentView.bounds.height)
    }

    /// The session's General page first, then Profiles' other places, every one editing the
    /// session's profile.
    func testTreeIsProfilesPlacesWithTheSessionsGeneralPage() throws {
        let tree = SettingsNavigation.editSessionTree
        XCTAssertEqual(tree.map(\.identifier),
                       [EditSessionGeneralPage.identifier] + (try profilePlaces()).map(\.identifier).filter {
                           // A session's own copy of a profile has no hotkey window, and
                           // Windows & Tabs is only about new windows and tabs.
                           $0 != "profiles.general" && $0 != ProfilesHotkeyPage.identifier && $0 != "profiles.window"
                       })
        XCTAssertTrue(tree.allSatisfy(\.isProfileScoped))
        guard case .page(let page) = tree[0].content else {
            return XCTFail("The session's General page should be a page")
        }
        XCTAssertTrue(page == EditSessionGeneralPage.self)
    }

    /// Opening on the General page, typing goes to the session's name, not to search.
    func testSessionNameIsFocused() throws {
        let controller = makeController(makeModel())
        controller.edit(profileGuid: terminalGuid, selectGeneral: true)
        controller.showWindow(nil)
        defer {
            controller.close()
        }
        controller.focusSessionName()
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let field = try XCTUnwrap(page.form?.control(forNodeIdentifier: EditSessionGeneralPage.sessionNameIdentifier) as? NSTextField)
        let editor = try XCTUnwrap(controller.window?.firstResponder as? NSText)
        XCTAssertTrue(editor.delegate === field)
    }

    func testTitleIsEditSession() {
        let controller = makeController(makeModel())
        XCTAssertEqual(controller.window?.title,
                       String(localized: "PreferencePanel.EditSessionWindowTitle",
                              defaultValue: "Edit Session",
                              comment: "Window title when editing the current session's settings"))
    }

    /// There's no profile list: the page edits the profile given, in the model given.
    func testPageEditsTheGivenProfileWithNoList() throws {
        let model = makeModel()
        let controller = makeController(model)
        controller.edit(profileGuid: browserGuid, selectGeneral: false)
        XCTAssertEqual(controller.profileGuid, browserGuid)
        controller.select(identifierPath: [ProfilesWebPage.identifier])
        XCTAssertEqual(controller.selectedPlace?.identifier, ProfilesWebPage.identifier)
        XCTAssertFalse(controller.content.profileList.isViewLoaded, "Edit Session has no profile list")
        controller.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(controller.content.shown?.view.frame.width, SettingsWindowController.pageWidth)

        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        XCTAssertEqual(page.profileGuid, browserGuid)
        let devNull = SettingReference(ProfileKey<Bool>.devNullMode)
        let checkbox = try XCTUnwrap(page.form?.control(for: devNull) as? NSButton)
        XCTAssertEqual(checkbox.state, .off)
        checkbox.performClick(nil)
        let browser = try XCTUnwrap(model.bookmark(withGuid: browserGuid))
        XCTAssertEqual(iTermProfilePreferences.object(forKey: devNull.name, inProfile: browser) as? Bool, true)
    }

    /// Places only some profiles have follow the profile given.
    func testPlacesFollowTheProfileGiven() {
        let controller = makeController(makeModel())
        controller.edit(profileGuid: terminalGuid, selectGeneral: true)
        XCTAssertEqual(controller.selectedPlace?.identifier, EditSessionGeneralPage.identifier)
        XCTAssertFalse(controller.sidebar.isListed([ProfilesWebPage.identifier]))
        controller.edit(profileGuid: browserGuid, selectGeneral: false)
        XCTAssertTrue(controller.sidebar.isListed([ProfilesWebPage.identifier]))
    }

    /// Editing another session's profile (Edit Session follows the current session) shows its
    /// values on the page shown.
    func testEditingAnotherProfileShowsItsValues() throws {
        let model = makeModel()
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other",
                           KEY_CUSTOM_COMMAND: kProfilePreferenceCommandTypeBrowserValue])
        let controller = makeController(model)
        controller.edit(profileGuid: browserGuid, selectGeneral: false)
        controller.select(identifierPath: [ProfilesWebPage.identifier])
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let checkbox = try XCTUnwrap(page.form?.control(for: SettingReference(ProfileKey<Bool>.instantReplay)) as? NSButton)
        let before = checkbox.state
        model.setBookmark(model.bookmark(withGuid: "other")!.merging(["Instant Replay": before == .off]) { $1 },
                          withGuid: "other")
        controller.edit(profileGuid: "other", selectGeneral: false)
        XCTAssertEqual(page.profileGuid, "other")
        XCTAssertNotEqual(checkbox.state, before)
    }

    /// Opening Edit Session again for the session it already shows refreshes the page, as the
    /// classic window does, so values changed since (like a tab title set from the menu) aren't
    /// shown stale, where typing would replace them.
    func testEditingTheSameSessionAgainRefreshesThePage() throws {
        let model = makeModel()
        let controller = makeController(model)
        let scope = iTermVariableScope.newSessionScope(with: iTermVariables(context: .session, owner: self))
        let session = SettingsEditedSession(scope: scope, isTmux: false)
        controller.edit(profileGuid: browserGuid, session: session, selectGeneral: false)
        controller.select(identifierPath: [ProfilesWebPage.identifier])
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let checkbox = try XCTUnwrap(page.form?.control(for: SettingReference(ProfileKey<Bool>.instantReplay)) as? NSButton)
        let before = checkbox.state
        let changed = model.bookmark(withGuid: browserGuid)!.merging(["Instant Replay": before == .off]) { $1 }
        model.setBookmark(changed, withGuid: browserGuid)
        controller.edit(profileGuid: browserGuid, session: session, selectGeneral: false)
        XCTAssertNotEqual(checkbox.state, before)
        withExtendedLifetime(scope) {}
    }

    /// A session changes its own profile without a notification; Edit Session is told.
    func testProfileChangedElsewhereShowsOnThePage() throws {
        let model = makeModel()
        let controller = makeController(model)
        controller.edit(profileGuid: browserGuid, selectGeneral: false)
        controller.select(identifierPath: [ProfilesWebPage.identifier])
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let checkbox = try XCTUnwrap(page.form?.control(for: SettingReference(ProfileKey<Bool>.instantReplay)) as? NSButton)
        let before = checkbox.state
        let changed = model.bookmark(withGuid: browserGuid)!.merging(["Instant Replay": before == .off]) { $1 }
        model.setBookmark(changed, withGuid: browserGuid)
        controller.profileDidChangeElsewhere()
        XCTAssertNotEqual(checkbox.state, before)
    }

    /// A session says its own profile changed (as for colors set by escape sequences) with its
    /// guid; Edit Session shows the new values for that profile only.
    func testSessionProfileDidChangeShowsOnThePage() throws {
        let model = makeModel()
        let controller = makeController(model)
        controller.edit(profileGuid: browserGuid, selectGeneral: false)
        controller.select(identifierPath: [ProfilesWebPage.identifier])
        let page = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        let checkbox = try XCTUnwrap(page.form?.control(for: SettingReference(ProfileKey<Bool>.instantReplay)) as? NSButton)
        let before = checkbox.state
        let changed = model.bookmark(withGuid: browserGuid)!.merging(["Instant Replay": before == .off]) { $1 }
        model.setBookmark(changed, withGuid: browserGuid)
        // Another profile's change isn't this one's.
        NotificationCenter.default.post(name: NSNotification.Name(kSessionProfileDidChange), object: terminalGuid)
        XCTAssertEqual(checkbox.state, before)
        NotificationCenter.default.post(name: NSNotification.Name(kSessionProfileDidChange), object: browserGuid)
        XCTAssertNotEqual(checkbox.state, before)
    }

    /// Placeholders open the classic panel at the session's profile.
    func testPlaceholdersOpenTheClassicPanelAtTheProfile() throws {
        let controller = makeControllerWithPlaceholder(makeModel())
        var opened = [SettingsClassicLocation]()
        controller.openClassic = { opened.append($0) }
        controller.edit(profileGuid: terminalGuid, selectGeneral: true)
        for path in [["profiles.placeholder"]] {
            controller.select(identifierPath: path)
            let placeholder = try XCTUnwrap(controller.content.shown as? SettingsPlaceholderViewController)
            _ = placeholder.view
            placeholder.button?.performClick(nil)
        }
        XCTAssertEqual(opened, [.inProfile(terminalGuid, .pane(.profiles))])
    }

    /// Edit Session commands open the new window. Following the current session updates a
    /// classic panel that's shown (opened from a placeholder), else the new window. With the new
    /// window off, always the classic panel.
    func testWhichWindowEditSessionGoesTo() {
        typealias R = SettingsRouter
        XCTAssertTrue(R.editSessionUsesNewWindow(usesNewWindow: true, makeKey: true, classicShown: true))
        XCTAssertTrue(R.editSessionUsesNewWindow(usesNewWindow: true, makeKey: false, classicShown: false))
        XCTAssertFalse(R.editSessionUsesNewWindow(usesNewWindow: true, makeKey: false, classicShown: true))
        XCTAssertFalse(R.editSessionUsesNewWindow(usesNewWindow: false, makeKey: true, classicShown: false))
    }

    /// Edit Session follows the current session while it's open. With the new window in use, a
    /// classic panel loaded but not shown (toggling a profile setting loads it unseen) doesn't
    /// count, or closing the new window wouldn't stop it coming back on every tab switch.
    func testWhenEditSessionFollowsTheCurrentSession() {
        typealias R = SettingsRouter
        XCTAssertTrue(R.editSessionIsLoaded(newWindowMade: true, usesNewWindow: true, classicShown: false, classicLoaded: false))
        XCTAssertFalse(R.editSessionIsLoaded(newWindowMade: false, usesNewWindow: true, classicShown: false, classicLoaded: true))
        XCTAssertTrue(R.editSessionIsLoaded(newWindowMade: false, usesNewWindow: true, classicShown: true, classicLoaded: true))
        // As before the new window: any loaded classic panel.
        XCTAssertTrue(R.editSessionIsLoaded(newWindowMade: false, usesNewWindow: false, classicShown: false, classicLoaded: true))
        XCTAssertFalse(R.editSessionIsLoaded(newWindowMade: false, usesNewWindow: false, classicShown: false, classicLoaded: false))
    }

    /// Edit Session's search, as its window makes it: its own pages, indexed for editing a session.
    private static let editSessionSearch = PagesSettingsSearch(tree: SettingsNavigation.editSessionTree,
                                                               editingSession: true,
                                                               profileTypes: { .all })

    /// Search finds settings on Edit Session's pages, where they are in its sidebar, and nothing
    /// outside it (such as Appearance, or Profiles › General).
    func testSearchFindsOnlyEditSessionPages() {
        let places = Set(SettingsNavigation.editSessionTree.map(\.identifier))
        for query in ["color", "tab", "window", "command"] {
            let results = Self.editSessionSearch.results(for: query)
            XCTAssertFalse(results.isEmpty, query)
            for result in results {
                XCTAssertEqual(result.identifierPath.count, 1, "\(query): \(result)")
                XCTAssertTrue(places.contains(result.identifierPath[0]), "\(query): \(result)")
            }
        }
    }

    /// A setting on Edit Session's own General page goes there, with its control highlighted,
    /// though Profiles › General isn't in Edit Session.
    func testSearchFindsTheSessionsGeneralPage() {
        let general = [EditSessionGeneralPage.identifier]
        let title = Self.editSessionSearch.results(for: "foreground job")
        XCTAssertTrue(title.contains { $0.identifierPath == general && $0.bindingIdentifier == "session.titleComponents" },
                      "\(title)")
        let badge = Self.editSessionSearch.results(for: "badge")
        XCTAssertTrue(badge.contains {
            $0.identifierPath == general &&
                $0.bindingIdentifier == SettingsBinding.setting(SettingReference(ProfileKey<String>.badgeText)).identifier
        }, "\(badge)")
        // Only Edit Session has it.
        let prevent = Self.editSessionSearch.results(for: "prevent automatic profile switching")
        XCTAssertTrue(prevent.contains { $0.identifierPath == general }, "\(prevent)")
    }

    /// A setting whose control Edit Session hides isn't a result there.
    func testSearchLeavesOutSettingsHiddenInEditSession() {
        let buffer = SettingReference(ProfileKey<Bool>.bufferInputByDefault).name
        XCTAssertFalse(Self.editSessionSearch.results(for: "buffer input").contains { $0.key == buffer })
        // Its section is hidden, though the control has no row of its own.
        XCTAssertFalse(Self.editSessionSearch.results(for: "environment for new sessions").contains {
            $0.bindingIdentifier == "terminal.locale"
        })
    }

    /// Top-level places have icons, as in Settings.
    func testEveryPlaceHasAnIcon() {
        for place in SettingsNavigation.editSessionTree {
            XCTAssertNotNil(place.icon, place.identifier)
            if let icon = place.icon {
                XCTAssertNotNil(NSImage(systemSymbolName: icon.rawValue, accessibilityDescription: nil), place.identifier)
            }
        }
    }

    /// Edit Session's placeholders say they open the classic Edit Session panel, not Settings.
    func testPlaceholderSaysEditSession() throws {
        let controller = makeControllerWithPlaceholder(makeModel())
        controller.edit(profileGuid: terminalGuid, selectGeneral: false)
        controller.select(identifierPath: ["profiles.placeholder"])
        let placeholder = try XCTUnwrap(controller.content.shown as? SettingsPlaceholderViewController)
        _ = placeholder.view
        let settings = SettingsPlaceholderViewController(place: placeholder.place)
        _ = settings.view
        XCTAssertTrue(placeholder.inEditSession)
        XCTAssertEqual(placeholder.button?.title,
                       String(localized: "Settings.Placeholder.EditSession.OpenClassic",
                              defaultValue: "Open in Classic Edit Session",
                              comment: "Button that opens the classic Edit Session window at the page that isn't in the new Edit Session window yet"))
        XCTAssertNotEqual(placeholder.button?.title, settings.button?.title)
        XCTAssertNotEqual(placeholder.message?.stringValue, settings.message?.stringValue)
    }

    /// Shell › Close (⌘W) and Close Terminal Window (⇧⌘W) close the window, as in the classic one.
    func testCloseCommandsCloseTheWindow() throws {
        let shell = try XCTUnwrap(NSApp.mainMenu?.items.compactMap(\.submenu).first { menu in
            menu.items.contains { $0.identifier?.rawValue == "Close" }
        })
        let actions = try ["Close", "Close Terminal Window"].map { identifier in
            try XCTUnwrap(shell.items.first { $0.identifier?.rawValue == identifier }?.action, identifier)
        }
        for action in actions {
            let controller = makeController(makeModel())
            var closed = false
            controller.didClose = { closed = true }
            controller.showWindow(nil)
            defer { controller.close() }
            let window = try XCTUnwrap(controller.window)
            XCTAssertTrue(window.isVisible)
            // The menu's action reaches the window's delegate, which is in the responder chain.
            XCTAssertTrue(window.delegate?.responds(to: action) == true, "\(action)")
            XCTAssertTrue(NSApp.sendAction(action, to: window.delegate, from: nil))
            XCTAssertFalse(window.isVisible, "\(action)")
            XCTAssertTrue(closed, "\(action)")
        }
    }

    /// Settings and Edit Session open in the same place at first; the second steps aside.
    func testSecondWindowStepsAsideFromTheFirst() {
        let other = NSRect(x: 100, y: 100, width: 935, height: 600)
        let moved = SettingsWindowController.frame(other, avoiding: other)
        XCTAssertEqual(moved, NSRect(x: 124, y: 76, width: 935, height: 600))
        let nearly = NSRect(x: 110, y: 195, width: 935, height: 500)
        XCTAssertEqual(SettingsWindowController.frame(nearly, avoiding: other),
                       NSRect(x: 124, y: 176, width: 935, height: 500))
        let apart = NSRect(x: 400, y: 100, width: 935, height: 600)
        XCTAssertEqual(SettingsWindowController.frame(apart, avoiding: other), apart)
        // Against the screen's right edge, it steps up and left instead.
        let screen = NSRect(x: 0, y: 0, width: 1035, height: 750)
        XCTAssertEqual(SettingsWindowController.frame(other, avoiding: other, within: screen),
                       NSRect(x: 76, y: 124, width: 935, height: 600))
        // Filling the screen's height, it can't step either way.
        let tall = NSRect(x: 100, y: 0, width: 935, height: 750)
        XCTAssertEqual(SettingsWindowController.frame(tall, avoiding: tall, within: screen), tall)
    }

    /// Pages in Edit Session know they're editing a session, and whether it's a tmux session
    /// (for settings that don't apply to one), and can reach its tab and window.
    func testPagesKnowTheSessionTheyEdit() throws {
        let controller = makeController(makeModel())
        let scope = iTermVariableScope.newSessionScope(with: iTermVariables(context: .session, owner: self))
        controller.edit(profileGuid: browserGuid, session: SettingsEditedSession(scope: scope, isTmux: true),
                        selectGeneral: true)
        let general = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        XCTAssertTrue(general.isEditingCurrentSession)
        XCTAssertTrue(general.isEditingTmuxSession)
        XCTAssertTrue(general.editedSession?.scope === scope)
        controller.select(identifierPath: [ProfilesWebPage.identifier])
        let web = try XCTUnwrap(controller.content.shown as? SettingsPageViewController)
        XCTAssertTrue(web.isEditingTmuxSession)

        // Following another session.
        controller.edit(profileGuid: browserGuid, session: SettingsEditedSession(scope: scope, isTmux: false),
                        selectGeneral: false)
        XCTAssertFalse(web.isEditingTmuxSession)
        withExtendedLifetime(scope) {}

        // Settings' pages edit shared profiles.
        let settings = SettingsWindowController(tree: SettingsNavigation.tree, persistent: false,
                                                search: StubSearch(), profileModel: makeModel())
        settings.content.profileList.select(guid: browserGuid)
        settings.select(identifierPath: ["profiles", ProfilesWebPage.identifier])
        let shared = try XCTUnwrap(settings.content.shown as? SettingsPageViewController)
        XCTAssertFalse(shared.isEditingCurrentSession)
    }
}
