//
//  ProfilesAutomaticSwitchingPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Automatic Switching page, and the same rules as the
//  classic Settings window edits them in Profiles › Advanced.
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

    /// Clicking − while a new last rule is being given a rule that another row already has leaves
    /// the other rules alone. Ending the edit rejects the repeated rule and removes its row, so the
    /// row the remove button found is then past the end of the list.
    func testRemovingANewRuleThatRepeatsAnother() throws {
        let model = makeModel([KEY_BOUND_HOSTS: ["a", "b"]])
        let (controller, editor) = try show(model)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        editor.addRule()
        XCTAssertEqual(editor.shownRules, ["a", "b", ""])
        let fieldEditor = try XCTUnwrap(window.firstResponder as? NSTextView, "The new rule is being edited")
        fieldEditor.string = "a"
        editor.removeRule()
        XCTAssertEqual(rules(model), ["a", "b"])
        XCTAssertEqual(editor.shownRules, ["a", "b"])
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

/// The automatic profile switching rules as the classic Settings window edits them, in
/// Profiles › Advanced.
final class ClassicAutomaticSwitchingRulesTests: XCTestCase {
    private let guid = "ClassicAutomaticSwitchingRulesTests"

    /// Loads the classic Settings window for a model whose one profile has `rules`, and moves the
    /// Advanced pane into a window of its own so that its rules can be edited without showing
    /// the Settings window. The caller closes both windows.
    private func show(rules: [String]) throws -> (ProfileModel, PreferencePanel, NSWindow, NSViewController, NSTableView) {
        let model = try XCTUnwrap(ProfileModel(name: "ClassicAutomaticSwitchingRulesTests"))
        model.addBookmark([KEY_GUID: guid, KEY_NAME: "Switching", KEY_BOUND_HOSTS: rules])
        model.setDefaultByGuid(guid)
        let panel = PreferencePanel(profileModel: model, editCurrentSessionMode: false)
        let panes = try XCTUnwrap(SettingsPanes.panes(of: panel))
        let profiles = try XCTUnwrap(panes.settings.compactMap { $0 as? ProfilePreferencesViewController }.first)
        profiles.selectGuid(guid)
        let advanced = try XCTUnwrap(panes.settings.first {
            String(describing: type(of: $0)) == "ProfilesAdvancedPreferencesViewController"
        })
        let table = try XCTUnwrap(SettingsPanes.outlet(named: "boundHostsTableView", of: advanced) as? NSTableView)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 800, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = advanced.view
        window.layoutIfNeeded()
        XCTAssertEqual(table.numberOfRows, rules.count)
        return (model, panel, window, advanced, table)
    }

    private func rules(_ model: ProfileModel) -> [String]? {
        model.bookmark(withGuid: guid)?[KEY_BOUND_HOSTS] as? [String]
    }

    private func clickRemove(_ advanced: NSViewController) {
        advanced.perform(NSSelectorFromString("removeBoundHost:"), with: nil)
    }

    /// Removing a rule while its text is being cleared removes that rule only, and not the rule
    /// after it as well.
    func testRemovingARuleBeingEditedRemovesOnlyThatRule() throws {
        let (model, panel, window, advanced, table) = try show(rules: ["a", "b", "c"])
        defer {
            window.close()
            panel.close()
        }
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        table.editColumn(0, row: 1, with: nil, select: true)
        let fieldEditor = try XCTUnwrap(window.firstResponder as? NSTextView)
        fieldEditor.string = ""
        clickRemove(advanced)
        XCTAssertEqual(rules(model), ["a", "c"])
        XCTAssertEqual(table.numberOfRows, 2)
    }

    /// Clicking − while a new last rule is being given a rule that another row already has leaves
    /// the other rules alone.
    func testRemovingANewRuleThatRepeatsAnother() throws {
        let (model, panel, window, advanced, table) = try show(rules: ["a", "b"])
        defer {
            window.close()
            panel.close()
        }
        advanced.perform(NSSelectorFromString("addBoundHost:"), with: nil)
        XCTAssertEqual(rules(model), ["a", "b", ""])
        let fieldEditor = try XCTUnwrap(window.firstResponder as? NSTextView, "The new rule is being edited")
        fieldEditor.string = "a"
        clickRemove(advanced)
        XCTAssertEqual(rules(model), ["a", "b"])
        XCTAssertEqual(table.numberOfRows, 2)
    }
}
