//
//  ProfilesKeysPagesTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Keys › General page.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesKeysPagesTests: XCTestCase {
    private let guid = "ProfilesKeysPagesTests"

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesKeysPagesTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "Keys"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel, page: SettingsPage = ProfilesKeyReportingPage()) -> SettingsPageViewController {
        XCTAssertEqual(page.define().validate(), [])
        let controller = SettingsPageViewController(page: page, profileModel: model)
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

    private func choose(tag: Int, in popup: NSPopUpButton) {
        popup.selectItem(withTag: tag)
        _ = popup.target?.perform(popup.action, with: popup)
    }

    /// Option keys send Normal, Meta or Esc+; apps may be allowed to change that.
    func testOptionKeys() throws {
        let model = makeModel([KEY_OPTION_KEY_SENDS: Int(iTermOptionKeyBehavior.OPT_NORMAL.rawValue)])
        let controller = show(model, page: ProfilesModifierKeysPage())
        let left = try XCTUnwrap(try control(controller, ProfileKey<Int>.optionKeySends) as? NSPopUpButton)
        choose(tag: Int(iTermOptionKeyBehavior.OPT_ESC.rawValue), in: left)
        XCTAssertEqual(try profile(model)[KEY_OPTION_KEY_SENDS] as? Int, Int(iTermOptionKeyBehavior.OPT_ESC.rawValue))
        let changeable = try XCTUnwrap(try control(controller, ProfileKey<Bool>.leftOptionKeyChangeable) as? NSButton)
        XCTAssertTrue(changeable.isEnabled)
    }

    /// Control, command and fn can act as Hyper, Meta or Super.
    func testExtendedModifiers() throws {
        let model = makeModel()
        let controller = show(model, page: ProfilesModifierKeysPage())
        let fn = try XCTUnwrap(try control(controller, ProfileKey<Int>.functionKey) as? NSPopUpButton)
        XCTAssertEqual(fn.itemTitles.dropFirst(), ["Hyper", "Meta", "Super"])
        choose(tag: 3, in: fn)
        XCTAssertEqual(try profile(model)[KEY_FUNCTION] as? Int, 3)
    }

    /// “Delete key sends ^H” is a binding for the delete key.
    func testDeleteSendsControlH() throws {
        let model = makeModel([KEY_KEYBOARD_MAP: [:] as [String: Any]])
        let controller = show(model)
        let checkbox = try XCTUnwrap(try node(controller, "keys.deleteSendsCtrlH") as? NSButton)
        XCTAssertEqual(checkbox.state, .off)
        checkbox.performClick(nil)
        XCTAssertTrue(ProfileKeyMappingSettings.deleteSendsControlH(try profile(model)[KEY_KEYBOARD_MAP] as? [AnyHashable: Any]))
        XCTAssertEqual(checkbox.state, .on)
        checkbox.performClick(nil)
        XCTAssertFalse(ProfileKeyMappingSettings.deleteSendsControlH(try profile(model)[KEY_KEYBOARD_MAP] as? [AnyHashable: Any]))
    }

    /// The hotkey window's settings are on the page, enabled when it has a hotkey.
    func testHotkeyWindow() throws {
        let model = makeModel([KEY_HAS_HOTKEY: false])
        let controller = show(model, page: ProfilesHotkeyPage())
        let checkbox = try XCTUnwrap(try control(controller, ProfileKey<Bool>.hasHotkey) as? NSButton)
        let recorder = try XCTUnwrap(try node(controller, "hotkey.shortcut") as? HotkeyRecorderField)
        let floats = try XCTUnwrap(try control(controller, ProfileKey<Bool>.hotKeyWindowFloats) as? NSButton)
        XCTAssertFalse(recorder.input.isEnabled)
        XCTAssertFalse(floats.isEnabled)
        checkbox.performClick(nil)
        XCTAssertEqual(try profile(model)[KEY_HAS_HOTKEY] as? Bool, true)
        XCTAssertTrue(recorder.input.isEnabled)
        XCTAssertTrue(floats.isEnabled)
        let floated = floats.state == .on
        floats.performClick(nil)
        XCTAssertEqual(iTermProfilePreferences.bool(forKey: KEY_HOTKEY_FLOAT, inProfile: try profile(model)), !floated)
    }

    /// Recording a hotkey stores it; clearing it brings up an additional one if there is one.
    /// Neither turns the hotkey window off: only its checkbox does.
    func testRecordingTheHotkey() throws {
        let model = makeModel([KEY_HAS_HOTKEY: true])
        let controller = show(model, page: ProfilesHotkeyPage())
        let recorder = try XCTUnwrap(try node(controller, "hotkey.shortcut") as? HotkeyRecorderField)
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option],
                                                   timestamp: 0, windowNumber: 0, context: nil,
                                                   characters: "t", charactersIgnoringModifiers: "t",
                                                   isARepeat: false, keyCode: 17))
        recorder.shortcutInputView(recorder.input, didReceiveKeyPress: event)
        XCTAssertEqual(try profile(model)[KEY_HOTKEY_KEY_CODE] as? Int, 17)
        XCTAssertEqual(try profile(model)[KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS] as? String, "t")
        XCTAssertEqual(try profile(model)[KEY_HAS_HOTKEY] as? Bool, true)
        recorder.shortcutInputView(recorder.input, didReceiveKeyPress: nil)
        XCTAssertEqual(try profile(model)[KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS] as? String, "")
        XCTAssertEqual(try profile(model)[KEY_HAS_HOTKEY] as? Bool, true, "Only the checkbox turns it off")

        let alternate = try XCTUnwrap(iTermShortcut(keyCode: 0, hasKeyCode: true, modifiers: [.command],
                                                    characters: "a", charactersIgnoringModifiers: "a"))
        let withAlternate = makeModel([KEY_HAS_HOTKEY: true, KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS: "t", KEY_HOTKEY_KEY_CODE: 17,
                                       KEY_HOTKEY_ALTERNATE_SHORTCUTS: [alternate.dictionaryValue]])
        let other = show(withAlternate, page: ProfilesHotkeyPage())
        let otherRecorder = try XCTUnwrap(try node(other, "hotkey.shortcut") as? HotkeyRecorderField)
        otherRecorder.shortcutInputView(otherRecorder.input, didReceiveKeyPress: nil)
        XCTAssertEqual(try profile(withAlternate)[KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS] as? String, "a")
        XCTAssertEqual((try profile(withAlternate)[KEY_HOTKEY_ALTERNATE_SHORTCUTS] as? [Any])?.count, 0)
        XCTAssertEqual(try profile(withAlternate)[KEY_HAS_HOTKEY] as? Bool, true)
    }

    /// Double-tap is stored on its own and leaves the checkbox alone.
    func testDoubleTap() throws {
        let model = makeModel([KEY_HAS_HOTKEY: true])
        let controller = show(model, page: ProfilesHotkeyPage())
        let doubleTap = try XCTUnwrap(try control(controller, ProfileKey<Bool>.hotKeyActivatedByModifier) as? NSButton)
        doubleTap.performClick(nil)
        XCTAssertEqual(try profile(model)[KEY_HOTKEY_ACTIVATE_WITH_MODIFIER] as? Bool, true)
        doubleTap.performClick(nil)
        XCTAssertEqual(try profile(model)[KEY_HOTKEY_ACTIVATE_WITH_MODIFIER] as? Bool, false)
        XCTAssertEqual(try profile(model)[KEY_HAS_HOTKEY] as? Bool, true)
    }

    /// Additional hotkeys go with a primary one.
    func testAdditionalHotkeysNeedAPrimaryOne() throws {
        let without = show(makeModel([KEY_HAS_HOTKEY: true]), page: ProfilesHotkeyPage())
        XCTAssertFalse(try XCTUnwrap(try node(without, "hotkey.additional") as? NSButton).isEnabled)
        let with = show(makeModel([KEY_HAS_HOTKEY: true, KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS: "t", KEY_HOTKEY_KEY_CODE: 17]),
                        page: ProfilesHotkeyPage())
        XCTAssertTrue(try XCTUnwrap(try node(with, "hotkey.additional") as? NSButton).isEnabled)
    }

    /// Repairing bindings is offered only when some are damaged.
    func testRepairIsHiddenWithoutDamagedBindings() throws {
        let controller = show(makeModel([KEY_KEYBOARD_MAP: [:] as [String: Any]]))
        XCTAssertTrue(try node(controller, "keys.repairBindings").isHiddenOrHasHiddenAncestor)
    }

    /// Only preset bindings that the profile also binds conflict with CSI u.
    func testBindingsIncompatibleWithCSIu() {
        XCTAssertTrue(ProfileKeyMappingSettings.bindingsIncompatibleWithCSIu(profile: [KEY_KEYBOARD_MAP: [:] as [String: Any]]).isEmpty)
    }
}

/// Help buttons: a ? after the title of a checkbox, a row or a section, as in the classic window.
final class SettingsHelpButtonTests: XCTestCase {
    private func helpButtons(in view: NSView) -> [SettingsFormHelpButton] {
        view.subviews.flatMap { subview -> [SettingsFormHelpButton] in
            ((subview as? SettingsFormHelpButton).map { [$0] } ?? []) + helpButtons(in: subview)
        }
    }

    func testPagesHaveTheirHelpButtons() {
        let context = FakeSettingsConditionContext()
        func count(_ page: SettingsPage) -> Int {
            let form = SettingsFormRenderer(context: context).render(page.define())
            form.refresh(in: context)
            return helpButtons(in: form.view).count
        }
        // Treat ⌥ as Alt and Other Modifiers.
        XCTAssertEqual(count(ProfilesModifierKeysPage()), 2)
        // CSI u.
        XCTAssertEqual(count(ProfilesKeyReportingPage()), 1)
        // Buffer input, and the snippets filter (shown only in Edit Session).
        XCTAssertEqual(count(ProfilesSessionPage()), 2)
        // Archive.
        XCTAssertEqual(count(ProfilesLogsPage()), 1)
        // The shell integration section.
        XCTAssertEqual(count(ProfilesTerminalPage()), 1)
        // The title and the snippets filter.
        XCTAssertEqual(count(ProfilesGeneralPage()), 2)
    }

    /// A row's help button doesn't push its title onto two lines: the column the stretching
    /// controls start at leaves room for it.
    func testHelpButtonLeavesRoomForItsTitle() throws {
        let context = FakeSettingsConditionContext()
        let form = SettingsFormRenderer(context: context).render(ProfilesGeneralPage().define())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 640, height: 2400),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = form.view
        form.refresh(in: context)
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        func find(_ view: NSView, _ predicate: (NSView) -> Bool) -> NSView? {
            if predicate(view) {
                return view
            }
            for subview in view.subviews {
                if let found = find(subview, predicate) {
                    return found
                }
            }
            return nil
        }
        let title = try XCTUnwrap(find(form.view) { ($0 as? NSTextField)?.stringValue == "Snippets filter" } as? NSTextField)
        let field = try XCTUnwrap(form.control(for: SettingReference(ProfileKey<[Any]>.snippetsFilter)))
        let row = try XCTUnwrap(title.superview)
        let help = try XCTUnwrap(row.subviews.first { $0 is SettingsFormHelpButton })
        let lineHeight = ceil((title.font ?? .systemFont(ofSize: NSFont.systemFontSize)).boundingRectForFont.height)
        XCTAssertLessThan(title.frame.height, lineHeight * 1.6, "One line")
        XCTAssertLessThanOrEqual(help.convert(help.bounds, to: nil).maxX, field.convert(field.bounds, to: nil).minX)
    }

    /// Help ends with a link to learn more when there's a page for it.
    func testLearnMoreLink() {
        let help = SettingsHelp(content: .text("Some help."), learnMore: URL(string: "https://iterm2.com/x.html"))
        let markdown = SettingsHelpText.markdown(for: help)
        XCTAssertEqual(markdown, "Some help.\n\n[Learn More](https://iterm2.com/x.html)")
    }

    /// A browser profile has a hotkey window too, but not the terminal's key settings.
    func testBrowserProfilesHaveOnlyTheHotkeyPage() throws {
        let terminalOnly: Set<String> = [ProfilesModifierKeysPage.identifier, ProfilesKeyReportingPage.identifier]
        let context = FakeSettingsConditionContext()
        context.profileType = .browser
        let places = SettingsNavigation.tree.flatMap(\.pages)
        for location in places where terminalOnly.contains(location.page.identifier) {
            XCTAssertFalse(location.visibleCondition?.evaluate(in: context) ?? true, location.page.identifier)
        }
        let hotkey = try XCTUnwrap(places.first { $0.page == ProfilesHotkeyPage.self })
        XCTAssertTrue(hotkey.visibleCondition?.evaluate(in: context) ?? true)
    }
}
