//
//  ProfilesKeyBindingsPageTests.swift
//  ModernTests
//
//  The new Settings window's Profiles › Keys › Key Bindings page.
//

import XCTest
@testable import iTerm2SharedARC

final class ProfilesKeyBindingsPageTests: XCTestCase {
    private let guid = "ProfilesKeyBindingsPageTests"

    private func makeModel() -> ProfileModel {
        let model = ProfileModel(name: "ProfilesKeyBindingsPageTests")!
        model.addBookmark([KEY_GUID: guid, KEY_NAME: "Key Bindings", KEY_KEYBOARD_MAP: [:]])
        model.setDefaultByGuid(guid)
        return model
    }

    private func show(_ model: ProfileModel) throws -> (SettingsPageViewController, SettingsHostedEditor, NSWindow) {
        XCTAssertEqual(ProfilesKeyBindingsPage().define().validate(), [])
        let controller = SettingsPageViewController(page: ProfilesKeyBindingsPage(), profileModel: model)
        controller.select(profileGuid: guid)
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 514, height: 800),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "profiles.keyBindings.editor") as? SettingsHostedEditor)
        return (controller, editor, window)
    }

    /// Adding a binding, as importing does (at NSNotFound), stores it in the profile edited, in
    /// the page's model.
    func testImportedBindingIsStored() throws {
        let model = makeModel()
        let (controller, editor, window) = try show(model)
        defer {
            window.close()
            withExtendedLifetime(controller) {}
        }
        let delegate = try XCTUnwrap(editor.owner as? ProfileKeyMappingDelegate)
        let keyMapping = try XCTUnwrap(editor.viewController as? iTermKeyMappingViewController)
        let keystroke = iTermKeystroke.withCharacter(unichar(UInt8(ascii: "x")), modifierFlags: [.command, .control])
        let action = try XCTUnwrap(iTermKeyBindingAction.withAction(KEY_ACTION.ACTION_ESCAPE_SEQUENCE, parameter: "hi",
                                                                     escaping: .common, applyMode: .currentSession))
        delegate.keyMapping(keyMapping, didChangeItem: iTermOr.first(keystroke), at: NSNotFound,
                            to: action, isAddition: true)
        let profile = try XCTUnwrap(model.bookmark(withGuid: guid))
        XCTAssertEqual(iTermKeyMappings.keystrokesInKeyMappings(inProfile: profile), [keystroke])
    }

    /// The editor doesn't keep the page's view alive (it once did, through its placeholder).
    func testNoRetainCycle() throws {
        weak var weakEditor: SettingsHostedEditor?
        try autoreleasepool {
            let (controller, editor, window) = try show(makeModel())
            weakEditor = editor
            window.contentView = nil
            window.close()
            withExtendedLifetime(controller) {}
        }
        XCTAssertNil(weakEditor)
    }
}
