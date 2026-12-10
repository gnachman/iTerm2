//
//  AIPagesTests.swift
//  ModernTests
//
//  The new Settings window's pages under General › AI.
//

import XCTest
@testable import iTerm2SharedARC

final class AIPagesTests: XCTestCase {
    func testPagesValidate() {
        for page in [AIFeaturesPage(), AIPromptsPage(), AIGeneralPage()] as [SettingsPage] {
            XCTAssertEqual(page.define().validate(), [], "\(type(of: page))")
        }
    }

    /// Each chat permission stores its choice; checking the terminal's state says “Provide
    /// Automatically” for allowing it.
    func testChatPermissions() throws {
        let context = FakeSettingsConditionContext()
        let runCommands = SettingReference(GlobalKey<Int>.aiPermissionRunCommands)
        let checkState = SettingReference(GlobalKey<Int>.aiPermissionCheckTerminalState)
        context.values[runCommands] = 2
        context.values[checkState] = 0
        let form = SettingsFormRenderer(context: context).render(AIFeaturesPage().define())
        form.refresh(in: context)
        let run = try XCTUnwrap(form.control(for: runCommands) as? NSPopUpButton)
        XCTAssertEqual(run.selectedTag(), 2)
        run.selectItem(withTag: 1)
        _ = run.target?.perform(run.action, with: run)
        XCTAssertEqual(context.values[runCommands] as? Int, 1)
        let check = try XCTUnwrap(form.control(for: checkState) as? NSPopUpButton)
        XCTAssertEqual(check.item(at: 1)?.title, "Provide Automatically")
    }

    /// Every prompt is in the menu, by its tag, and choosing one shows it.
    func testPromptEditorShowsTheChosenPrompt() {
        let editor = AIPromptEditor()
        XCTAssertEqual(editor.selector.itemArray.filter { !$0.isSeparatorItem }.map(\.tag), Array(0...9))
        XCTAssertEqual(editor.textView.string, iTermPreferences.string(forKey: kPreferenceKeyAIPrompt) ?? "")
        editor.selector.selectItem(withTag: Int(iTermAIPrompt.chatIcon.rawValue))
        _ = editor.selector.target?.perform(editor.selector.action, with: editor.selector)
        XCTAssertEqual(editor.textView.string, iTermPreferences.string(forKey: kPreferenceKeyAIPromptChatIcon) ?? "")
    }

    /// The default model's items are its models' identifiers, not their places in the list, so a
    /// menu left up while the manual models change can't choose the wrong one.
    func testDefaultModelItemsAreIdentifiers() throws {
        let context = FakeSettingsConditionContext()
        let form = SettingsFormRenderer(context: context).render(AIGeneralPage().define())
        form.refresh(in: context)
        let popup = try XCTUnwrap(form.control(forNodeIdentifier: "AiModel") as? NSPopUpButton)
        XCTAssertEqual(popup.itemArray.filter { !$0.isSeparatorItem }.map { $0.representedObject as? String },
                       AIModelSettings.shared.defaultModelMenuItems.map(\.identifier))
    }

    /// The prompt can be edited only while AI may be used.
    func testPromptIsEditableOnlyWhenAIIsAllowed() throws {
        let context = FakeSettingsConditionContext()
        let form = SettingsFormRenderer(context: context).render(AIPromptsPage().define())
        form.refresh(in: context)
        let editor = try XCTUnwrap(form.control(forNodeIdentifier: "general.ai.prompts.editor") as? AIPromptEditor)
        XCTAssertFalse(editor.textView.isEditable)
        XCTAssertFalse(editor.reset.isEnabled)
        XCTAssertTrue(editor.selector.isEnabled, "Prompts can still be read")
        context.states = [AIPluginStatus.aiAllowed]
        form.refresh(in: context)
        XCTAssertTrue(editor.textView.isEditable)
    }

    /// Turning the advanced setting that allows AI on or off while Settings is open updates the
    /// page: the consent checkbox's state follows it, and the plugin is checked again (it says
    /// it isn't allowed by an administrator when AI isn't allowed).
    func testAllowingAIIsFollowedWhileShown() throws {
        let name = NSNotification.Name(iTermAdvancedSettingsDidChange)
        let source = try XCTUnwrap(SettingsStateRegistry.shared.source(for: AIGeneralPage.generativeAIAllowed))
        XCTAssertTrue(source.changes.contains(name))

        var allowed = true
        var checks = 0
        let status = AIPluginStatus(validatePlugin: { _ in checks += 1 }, isAllowed: { allowed })
        status.startWatching()
        defer { status.stopWatching() }
        XCTAssertEqual(checks, 1)
        // Another advanced setting changed: no need to check again.
        NotificationCenter.default.post(name: name, object: nil)
        XCTAssertEqual(checks, 1)
        allowed = false
        NotificationCenter.default.post(name: name, object: nil)
        XCTAssertEqual(checks, 2)
        // Once no page shows it, it doesn't follow the setting.
        status.stopWatching()
        allowed = true
        NotificationCenter.default.post(name: name, object: nil)
        XCTAssertEqual(checks, 2)
        status.startWatching()
    }
}
