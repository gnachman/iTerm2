//
//  ProfilesAutomaticSwitchingPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Automatic Switching page.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesAutomaticSwitchingPageTests: XCTestCase {
    private let guid = "ProfilesAutomaticSwitchingPageTests"

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesAutomaticSwitchingPageTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "Switching"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel) throws -> (SettingsPageViewController, AutomaticSwitchingRulesEditor) {
        XCTAssertEqual(ProfilesAutomaticSwitchingPage().define().validate(), [])
        let controller = SettingsPageViewController(page: ProfilesAutomaticSwitchingPage(), profileModel: model)
        controller.select(profileGuid: guid)
        _ = controller.view
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "automaticSwitching.rules") as? AutomaticSwitchingRulesEditor)
        return (controller, editor)
    }

    private func rules(_ model: ProfileModel) -> [String]? {
        model.bookmark(withGuid: guid)?[KEY_BOUND_HOSTS] as? [String]
    }

    /// Rules are added, edited and removed; an empty or repeated rule isn't kept.
    func testEditingRules() throws {
        let model = makeModel([KEY_BOUND_HOSTS: ["example.com"]])
        let (controller, editor) = try show(model)
        defer {
            withExtendedLifetime(controller) {}
        }
        XCTAssertEqual(editor.shownRules, ["example.com"])
        editor.addRule()
        XCTAssertEqual(rules(model), ["example.com"], "An empty rule isn't stored while it's added")
        XCTAssertEqual(editor.shownRules, ["example.com", ""])
        editor.commit("user@host", at: 1)
        XCTAssertEqual(rules(model), ["example.com", "user@host"])
        editor.addRule()
        editor.commit("example.com", at: 2)
        XCTAssertEqual(rules(model), ["example.com", "user@host"], "A repeated rule isn't kept")
        editor.addRule()
        editor.commit("", at: 2)
        XCTAssertEqual(rules(model), ["example.com", "user@host"], "An empty rule isn't kept")
        editor.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        editor.removeRule()
        XCTAssertEqual(rules(model), ["user@host"])
    }

    /// Removing a rule while it's being edited removes that rule only, even when ending the edit
    /// already removed it (here, because its text was cleared).
    func testRemovingARuleBeingEditedRemovesOnlyThatRule() throws {
        let model = makeModel([KEY_BOUND_HOSTS: ["a", "b", "c"]])
        let (controller, editor) = try show(model)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        editor.tableView.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        editor.tableView.editColumn(0, row: 1, with: nil, select: true)
        let fieldEditor = try XCTUnwrap(window.firstResponder as? NSTextView)
        fieldEditor.string = ""
        editor.removeRule()
        XCTAssertEqual(rules(model), ["a", "c"])
        XCTAssertEqual(editor.shownRules, ["a", "c"])
    }

    /// A rule's text is centered in its row: the row is as tall as the text it shows, since a
    /// cell draws its text at the top of a taller row.
    func testRuleTextIsVerticallyCentered() throws {
        let model = makeModel([KEY_BOUND_HOSTS: ["a"]])
        let (_, editor) = try show(model)
        let table = editor.tableView
        let cell = try XCTUnwrap(table.preparedCell(atColumn: 0, row: 0))
        XCTAssertEqual(table.rect(ofRow: 0).height - table.intercellSpacing.height,
                       ceil(cell.cellSize.height), accuracy: 1)
    }

    /// A session's own profile isn't switched to, so Edit Session can't edit the rules.
    func testEditSessionCantEditRules() throws {
        let context = FakeSettingsConditionContext()
        context.isEditingCurrentSession = true
        let form = SettingsFormRenderer(context: context).render(ProfilesAutomaticSwitchingPage().define())
        form.refresh(in: context)
        let editor = try XCTUnwrap(form.control(forNodeIdentifier: "automaticSwitching.rules") as? AutomaticSwitchingRulesEditor)
        XCTAssertFalse(editor.tableView.isEnabled)
    }

    /// The page is for terminal profiles, in its own place under Profiles.
    func testIsListedForTerminalProfiles() {
        XCTAssertTrue(SettingsPageCatalog.newWindowOnly.contains { $0 == ProfilesAutomaticSwitchingPage.self })
    }
}
