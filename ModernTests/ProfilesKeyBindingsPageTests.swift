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

    /// The edit sheet's result goes to the profile it was opened for: if another profile is
    /// shown when it closes (Edit Session followed another session), nothing is changed.
    func testEditSheetChangesOnlyTheProfileItWasOpenedFor() throws {
        let model = makeModel()
        model.addBookmark([KEY_GUID: "other", KEY_NAME: "Other", KEY_KEYBOARD_MAP: [:]])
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
        delegate.keyMappingWillBeginEditing(keyMapping)
        controller.select(profileGuid: "other")
        delegate.keyMapping(keyMapping, didChangeItem: iTermOr.first(keystroke), at: -1,
                            to: action, isAddition: true)
        delegate.keyMappingDidEndEditing(keyMapping)
        let other = try XCTUnwrap(model.bookmark(withGuid: "other"))
        XCTAssertEqual(iTermKeyMappings.keystrokesInKeyMappings(inProfile: other), [])
        // A sheet opened for the profile shown changes it.
        delegate.keyMappingWillBeginEditing(keyMapping)
        delegate.keyMapping(keyMapping, didChangeItem: iTermOr.first(keystroke), at: -1,
                            to: action, isAddition: true)
        delegate.keyMappingDidEndEditing(keyMapping)
        let changed = try XCTUnwrap(model.bookmark(withGuid: "other"))
        XCTAssertEqual(iTermKeyMappings.keystrokesInKeyMappings(inProfile: changed), [keystroke])
    }

    /// A selected binding that's gone from the profile since (a dynamic profile reloaded, or a
    /// script removed it) is skipped, and the rest are removed.
    func testRemovingAStaleBindingRemovesTheRest() throws {
        let model = makeModel()
        let (controller, editor, window) = try show(model)
        defer {
            window.close()
            withExtendedLifetime(controller) {}
        }
        let delegate = try XCTUnwrap(editor.owner as? ProfileKeyMappingDelegate)
        let keyMapping = try XCTUnwrap(editor.viewController as? iTermKeyMappingViewController)
        let keystroke = iTermKeystroke.withCharacter(unichar(UInt8(ascii: "x")), modifierFlags: [.command, .control])
        let stale = iTermKeystroke.withCharacter(unichar(UInt8(ascii: "y")), modifierFlags: [.command, .control])
        let action = try XCTUnwrap(iTermKeyBindingAction.withAction(KEY_ACTION.ACTION_ESCAPE_SEQUENCE, parameter: "hi",
                                                                     escaping: .common, applyMode: .currentSession))
        delegate.keyMapping(keyMapping, didChangeItem: iTermOr.first(keystroke), at: NSNotFound,
                            to: action, isAddition: true)
        delegate.keyMapping(keyMapping, remove: [stale, keystroke], touchbarItems: [])
        let profile = try XCTUnwrap(model.bookmark(withGuid: guid))
        XCTAssertEqual(iTermKeyMappings.keystrokesInKeyMappings(inProfile: profile), [])
    }

    /// The same for the global bindings: a binding that's gone is skipped.
    func testRemovingAStaleGlobalBindingChangesNothing() {
        let stale = iTermKeystroke.withCharacter(unichar(UInt8(ascii: "y")),
                                                 modifierFlags: [.command, .control, .option, .shift])
        XCTAssertFalse(iTermKeyMappings.sortedGlobalKeystrokes().contains(stale))
        let before = iTermKeyMappings.globalKeyMap() as NSDictionary
        GlobalKeyMappingDelegate().keyMapping(nil, remove: [stale], touchbarItems: [])
        XCTAssertEqual(iTermKeyMappings.globalKeyMap() as NSDictionary, before)
    }

    /// − removes the selected bindings, so it's disabled while none is selected; its rows are
    /// shaded alternately, as the new window's own lists are.
    func testRemoveNeedsASelection() throws {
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
        keyMapping.reloadData()
        func views(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap(views)
        }
        let all = views(editor)
        let buttons = try XCTUnwrap(all.compactMap { $0 as? SettingsListButtons }.first)
        let table = try XCTUnwrap(all.compactMap { $0 as? NSTableView }.first)
        XCTAssertTrue(table.usesAlternatingRowBackgroundColors)
        XCTAssertGreaterThan(table.numberOfRows, 0)
        table.deselectAll(nil)
        XCTAssertFalse(buttons.isEnabled(.remove))
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        XCTAssertTrue(buttons.isEnabled(.remove))
        table.deselectAll(nil)
        XCTAssertFalse(buttons.isEnabled(.remove))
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

    /// Keys › Key Bindings: the leader, the physical-key checkbox, and the global editor (with
    /// Touch Bar items), filling the page.
    func testGlobalPage() throws {
        XCTAssertEqual(KeysKeyBindingsPage().define().validate(), [])
        let controller = SettingsPageViewController(page: KeysKeyBindingsPage())
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 785, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = controller.view
        window.layoutIfNeeded()
        window.layoutIfNeeded()
        defer {
            window.close()
        }
        XCTAssertNotNil(controller.form?.control(forNodeIdentifier: "keys.leader") as? LeaderField)
        XCTAssertNotNil(controller.form?.control(for: SettingReference(GlobalKey<Bool>.languageAgnosticKeyBindings)))
        let editor = try XCTUnwrap(controller.form?.control(forNodeIdentifier: "keys.keyBindings.editor") as? SettingsHostedEditor)
        XCTAssertTrue(editor.owner is GlobalKeyMappingDelegate)
        XCTAssertGreaterThan(editor.frame.height, 400)
    }
}
