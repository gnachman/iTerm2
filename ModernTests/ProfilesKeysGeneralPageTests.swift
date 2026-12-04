//
//  ProfilesKeysGeneralPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Keys › General page.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesKeysGeneralPageTests: XCTestCase {
    private let guid = "ProfilesKeysGeneralPageTests"

    private func makeModel(_ values: [String: Any] = [:]) -> ProfileModel {
        let model = ProfileModel(name: "ProfilesKeysGeneralPageTests")!
        var profile: [String: Any] = [KEY_GUID: guid, KEY_NAME: "Keys"]
        profile.merge(values) { _, new in new }
        model.addBookmark(profile)
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel) -> SettingsPageViewController {
        XCTAssertEqual(ProfilesKeysGeneralPage().define().validate(), [])
        let controller = SettingsPageViewController(page: ProfilesKeysGeneralPage(), profileModel: model)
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
        let controller = show(model)
        let left = try XCTUnwrap(try control(controller, ProfileKey<Int>.optionKeySends) as? NSPopUpButton)
        choose(tag: Int(iTermOptionKeyBehavior.OPT_ESC.rawValue), in: left)
        XCTAssertEqual(try profile(model)[KEY_OPTION_KEY_SENDS] as? Int, Int(iTermOptionKeyBehavior.OPT_ESC.rawValue))
        let changeable = try XCTUnwrap(try control(controller, ProfileKey<Bool>.leftOptionKeyChangeable) as? NSButton)
        XCTAssertTrue(changeable.isEnabled)
    }

    /// Control, command and fn can act as Hyper, Meta or Super.
    func testExtendedModifiers() throws {
        let model = makeModel()
        let controller = show(model)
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

    /// With a hotkey chosen, the checkbox turns the hotkey window on and off, and Configure… is
    /// for when it's on.
    func testHotkeyWindow() throws {
        let model = makeModel([KEY_HAS_HOTKEY: false, KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS: "t"])
        let controller = show(model)
        let checkbox = try XCTUnwrap(try node(controller, "keys.hasHotkey") as? NSButton)
        let configure = try XCTUnwrap(try node(controller, "keys.configureHotkey") as? NSButton)
        XCTAssertFalse(configure.isEnabled)
        checkbox.performClick(nil)
        XCTAssertEqual(try profile(model)[KEY_HAS_HOTKEY] as? Bool, true)
        XCTAssertTrue(configure.isEnabled)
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
