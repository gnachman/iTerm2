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
        for page in [AIFeaturesPage()] as [SettingsPage] {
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
}
