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

final class SettingsEditSessionTests: XCTestCase {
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

    private func profilePlaces() throws -> [SettingsCategory] {
        let profiles = try XCTUnwrap(SettingsNavigation.tree.first { $0.identifier == "profiles" })
        guard case .categories(let places) = profiles.content else {
            XCTFail("Profiles has no places")
            return []
        }
        return places
    }

    /// The session's General page first, then Profiles' other places, every one editing the
    /// session's profile.
    func testTreeIsProfilesPlacesWithTheSessionsGeneralPage() throws {
        let tree = SettingsNavigation.editSessionTree
        XCTAssertEqual(tree.map(\.identifier),
                       ["session.general"] + (try profilePlaces()).map(\.identifier).filter { $0 != "profiles.general" })
        XCTAssertTrue(tree.allSatisfy(\.isProfileScoped))
        guard case .classic(let location) = tree[0].content else {
            return XCTFail("The session's General page should open the classic panel")
        }
        XCTAssertEqual(location, .profilesGeneral)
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
        XCTAssertEqual(controller.selectedPlace?.identifier, "session.general")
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

    /// Placeholders open the classic panel at the session's profile: General at its General tab.
    func testPlaceholdersOpenTheClassicPanelAtTheProfile() throws {
        let controller = makeController(makeModel())
        var opened = [SettingsClassicLocation]()
        controller.openClassic = { opened.append($0) }
        controller.edit(profileGuid: terminalGuid, selectGeneral: true)
        for path in [["session.general"], ["profiles.colors"]] {
            controller.select(identifierPath: path)
            let placeholder = try XCTUnwrap(controller.content.shown as? SettingsPlaceholderViewController)
            _ = placeholder.view
            placeholder.button?.performClick(nil)
        }
        XCTAssertEqual(opened, [.inProfile(terminalGuid, .profilesGeneral),
                                .inProfile(terminalGuid, .setting("Use Tab Color"))])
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

    /// Search finds settings under Profiles, where they are in Edit Session, but not Profiles ›
    /// General's (most aren't on the session's General page) or anything outside Profiles.
    func testSearchFindsOnlyProfileSettings() {
        let base = StubSearch()
        base.results = [
            SettingsSearchResult(title: "Colors", identifierPath: ["profiles", "profiles.colors"], key: "Use Tab Color"),
            SettingsSearchResult(title: "Command", identifierPath: ["profiles", "profiles.general"], key: "Command"),
            SettingsSearchResult(title: "Panes", identifierPath: ["appearance", AppearancePanesPage.identifier], key: "x"),
            SettingsSearchResult(title: "Bindings", identifierPath: ["profiles", "profiles.keys", "profiles.keys.keyBindings"], key: "y"),
            SettingsSearchResult(title: "Nowhere", identifierPath: ["profiles"], key: "z"),
        ]
        let search = EditSessionSettingsSearch(base)
        XCTAssertEqual(search.results(for: "").map(\.identifierPath),
                       [["profiles.colors"], ["profiles.keys", "profiles.keys.keyBindings"]])
    }
}
