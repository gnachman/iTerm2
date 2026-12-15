//
//  ProfilesGeneralPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › General page, and the token field the window's renderer
//  gained for it.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesGeneralPageTests: XCTestCase {
    private let guid = "ProfilesGeneralPageTests"

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesGeneralPageTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "General"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel) -> SettingsPageViewController {
        XCTAssertEqual(ProfilesGeneralPage().define().validate(), [])
        let controller = SettingsPageViewController(page: ProfilesGeneralPage(), profileModel: model)
        controller.select(profileGuid: guid)
        _ = controller.view
        return controller
    }

    private func profile(_ model: ProfileModel) throws -> [AnyHashable: Any] {
        try XCTUnwrap(model.bookmark(withGuid: guid))
    }

    private func control<T>(_ controller: SettingsPageViewController, _ key: ProfileKey<T>) throws -> NSView {
        try XCTUnwrap(controller.form?.control(for: SettingReference(key)))
    }

    private func node(_ controller: SettingsPageViewController, _ id: String) throws -> NSView {
        try XCTUnwrap(controller.form?.control(forNodeIdentifier: id))
    }

    private func choose(_ value: String, in controller: SettingsPageViewController) throws {
        let popup = try XCTUnwrap(try control(controller, ProfileKey<String>.customCommand) as? NSPopUpButton)
        let index = try XCTUnwrap(popup.itemArray.firstIndex { ($0.representedObject as? String) == value })
        popup.selectItem(at: index)
        _ = popup.target?.perform(popup.action, with: popup)
    }

    /// The login shell has no command to edit, so no field; other types say what to enter, and
    /// only SSH has Configure….
    func testCommandField() throws {
        let model = makeModel()
        let controller = show(model)
        let field = try XCTUnwrap(try node(controller, "general.commandLine") as? ProfileCommandField)
        XCTAssertTrue(field.isHiddenOrHasHiddenAncestor)
        try choose(ProfileCommandType.ssh.rawValue, in: controller)
        XCTAssertFalse(field.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(try profile(model)[KEY_CUSTOM_COMMAND] as? String, "SSH")
        XCTAssertTrue(field.isEditable)
        XCTAssertTrue(field.showsConfigureButton)
        XCTAssertEqual(field.placeholder, "Arguments to ssh")
    }

    /// Shell integration loads automatically for most shells, not for a command (which can run
    /// through the shell instead) or Apple's old bash, which says why.
    func testShellIntegrationOptions() throws {
        let model = makeModel([KEY_CUSTOM_COMMAND: "Custom Shell", KEY_COMMAND_LINE: "/bin/bash"])
        let controller = show(model)
        let load = try XCTUnwrap(try control(controller, ProfileKey<Bool>.loadShellIntegrationAutomatically) as? NSButton)
        let runInShell = try control(controller, ProfileKey<Bool>.runCommandInLoginShell)
        let reason = try XCTUnwrap(try node(controller, "general.shellIntegrationReason") as? NSTextField)
        XCTAssertFalse(load.isEnabled)
        XCTAssertEqual(reason.stringValue, "Shell integration needs a newer version of bash.")
        XCTAssertTrue(runInShell.isHiddenOrHasHiddenAncestor)
        try choose(ProfileCommandType.command.rawValue, in: controller)
        XCTAssertTrue(load.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(reason.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(runInShell.isHiddenOrHasHiddenAncestor)
        // A supported shell has nothing to say, so no row for it.
        try choose(ProfileCommandType.customShell.rawValue, in: controller)
        iTermProfilePreferences.setObject("/bin/zsh", forKey: KEY_COMMAND_LINE, inProfile: try profile(model), model: model)
        controller.form?.refresh(in: controller)
        XCTAssertTrue(load.isEnabled)
        var row: NSView? = reason
        while let candidate = row, !(candidate is SettingsFormRowView) {
            row = candidate.superview
        }
        XCTAssertTrue(try XCTUnwrap(row).isHidden, "The row goes, not just the text")
    }

    func testShellIntegrationRules() {
        let context = FakeSettingsConditionContext()
        let type = SettingReference(ProfileKey<String>.customCommand)
        let line = SettingReference(ProfileKey<String>.command)
        context.values[type] = "Custom Shell"
        context.values[line] = "/opt/homebrew/bin/fish -l"
        XCTAssertTrue(ShellIntegrationSupport.evaluate(in: context).enabled)
        context.values[line] = "/bin/tcsh"
        XCTAssertFalse(ShellIntegrationSupport.evaluate(in: context).enabled)
        XCTAssertEqual(ShellIntegrationSupport.evaluate(in: context).reason, "Automatic loading doesn’t work with tcsh")
        context.values[type] = "SSH"
        XCTAssertTrue(ShellIntegrationSupport.evaluate(in: context).enabled)
    }

    /// A text field grows with its text, up to ten lines, and shrinks again.
    func testTextFieldGrowsWithItsText() throws {
        let controller = show(makeModel())
        let field = try XCTUnwrap(try control(controller, ProfileKey<String>.initialText) as? SettingsFormTextField)
        XCTAssertTrue(field.growsWithContent)
        controller.view.frame = NSRect(x: 0, y: 0, width: 600, height: 2000)
        controller.view.layoutSubtreeIfNeeded()
        let oneLine = field.frame.height
        field.stringValue = String(repeating: "word ", count: 40)
        controller.view.layoutSubtreeIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        let several = field.frame.height
        XCTAssertGreaterThan(several, oneLine * 2)
        XCTAssertTrue(field.cell?.wraps ?? false)
        field.stringValue = String(repeating: "word ", count: 2000)
        controller.view.layoutSubtreeIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        let tallest = field.frame.height
        XCTAssertGreaterThan(tallest, several)
        XCTAssertLessThan(tallest, oneLine * 11, "No taller than ten lines")
        field.stringValue = "short"
        controller.view.layoutSubtreeIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(field.frame.height, oneLine, accuracy: 1)
    }

    /// The directory field is only for a chosen directory, and the advanced button only for the
    /// advanced configuration.
    func testInitialDirectory() throws {
        let model = makeModel([KEY_CUSTOM_DIRECTORY: "No"])
        let controller = show(model)
        let field = try control(controller, ProfileKey<String>.workingDirectory)
        let advanced = try node(controller, "general.advancedDirectory")
        XCTAssertTrue(field.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(advanced.isHiddenOrHasHiddenAncestor)
        let popup = try XCTUnwrap(try control(controller, ProfileKey<String>.customDirectory) as? NSPopUpButton)
        popup.selectItem(at: try XCTUnwrap(popup.itemArray.firstIndex { ($0.representedObject as? String) == "Yes" }))
        _ = popup.target?.perform(popup.action, with: popup)
        XCTAssertFalse(field.isHiddenOrHasHiddenAncestor)
        popup.selectItem(at: try XCTUnwrap(popup.itemArray.firstIndex { ($0.representedObject as? String) == "Advanced" }))
        _ = popup.target?.perform(popup.action, with: popup)
        XCTAssertTrue(field.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(advanced.isHiddenOrHasHiddenAncestor)
    }

    /// Tags are a token field stored as an array, trimmed.
    func testTags() throws {
        let model = makeModel([KEY_TAGS: ["work"]])
        let controller = show(model)
        let tags = try XCTUnwrap(try control(controller, ProfileKey<[Any]>.tags) as? SettingsFormTokenField)
        XCTAssertEqual(tags.tokens, ["work"])
        XCTAssertNotNil(tags.completions)
        tags.objectValue = ["work", " ssh "]
        tags.onChange?()
        XCTAssertEqual(try profile(model)[KEY_TAGS] as? [String], ["work", "ssh"])
    }

    /// Leaving the tags field without changing it (as after clicking into it) stores nothing:
    /// storing saves the profile and reloads every session's.
    func testUnchangedTagsAreNotStored() throws {
        for values in [[:], [KEY_TAGS: ["work"]]] as [[String: Any]] {
            let controller = show(makeModel(values))
            let tags = try XCTUnwrap(try control(controller, ProfileKey<[Any]>.tags) as? SettingsFormTokenField)
            var reloads = 0
            let observer = NotificationCenter.default.addObserver(forName: NSNotification.Name(kReloadAllProfiles),
                                                                  object: nil, queue: nil) { _ in reloads += 1 }
            tags.onChange?()
            NotificationCenter.default.removeObserver(observer)
            XCTAssertEqual(reloads, 0, "\(values)")
        }
    }

    /// A browser profile has an initial URL instead of a command and directory, and its icon
    /// choice is the page's favicon.
    func testBrowserProfiles() throws {
        let model = makeModel([KEY_CUSTOM_COMMAND: "Browser"])
        let controller = show(model)
        XCTAssertFalse(try control(controller, ProfileKey<String>.initialURL).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try node(controller, "general.commandLine").isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try control(controller, ProfileKey<String>.customDirectory).isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(try control(controller, ProfileKey<String>.badgeText).isHiddenOrHasHiddenAncestor)
        let icon = try XCTUnwrap(try node(controller, "general.icon") as? ProfileIconChooser)
        XCTAssertTrue(icon.titles.contains("Favicon"))
        XCTAssertFalse(try node(controller, "general.urlSchemes").isHiddenOrHasHiddenAncestor)

        let terminal = show(makeModel())
        XCTAssertTrue(try control(terminal, ProfileKey<String>.initialURL).isHiddenOrHasHiddenAncestor)
    }

    /// Showing another profile with a different command type changes neither profile's command
    /// line.
    func testSelectingAnotherProfileLeavesCommandLinesAlone() throws {
        let model = makeModel([KEY_CUSTOM_COMMAND: "Yes", KEY_COMMAND_LINE: "vim"])
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other", KEY_CUSTOM_COMMAND: "SSH", KEY_COMMAND_LINE: "host"])
        let controller = show(model)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 600, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.orderFront(nil)
        defer {
            window.orderOut(nil)
        }
        let field = try XCTUnwrap(try node(controller, "general.commandLine") as? ProfileCommandField)
        XCTAssertEqual(field.text, "vim")
        controller.select(profileGuid: "other")
        XCTAssertEqual(field.text, "host")
        controller.select(profileGuid: guid)
        XCTAssertEqual(field.text, "vim")
        XCTAssertEqual(model.bookmark(withGuid: "other")?[KEY_COMMAND_LINE] as? String, "host")
        XCTAssertEqual(try profile(model)[KEY_COMMAND_LINE] as? String, "vim")
    }

    /// Choosing a type again brings back what was typed for it.
    func testEachTypeRemembersItsCommandLine() throws {
        let model = makeModel([KEY_CUSTOM_COMMAND: "Yes", KEY_COMMAND_LINE: "vim"])
        let controller = show(model)
        try choose(ProfileCommandType.ssh.rawValue, in: controller)
        XCTAssertEqual(try profile(model)[KEY_COMMAND_LINE] as? String, "")
        iTermProfilePreferences.setObject("host", forKey: KEY_COMMAND_LINE, inProfile: try profile(model), model: model)
        try choose(ProfileCommandType.command.rawValue, in: controller)
        XCTAssertEqual(try profile(model)[KEY_COMMAND_LINE] as? String, "vim")
        try choose(ProfileCommandType.ssh.rawValue, in: controller)
        XCTAssertEqual(try profile(model)[KEY_COMMAND_LINE] as? String, "host")
    }

    /// A login shell that's zsh (or another supported shell) can load shell integration.
    func testLoginShellCanLoadShellIntegration() throws {
        let controller = show(makeModel())
        let load = try XCTUnwrap(try control(controller, ProfileKey<Bool>.loadShellIntegrationAutomatically) as? NSButton)
        let supported = ["bash", "fish", "nu", "xonsh", "zsh"].contains((ProfileCommandType.loginShellPath as NSString).lastPathComponent)
        XCTAssertEqual(load.isEnabled, supported && ProfileCommandType.loginShellPath != "/bin/bash")
    }
}
