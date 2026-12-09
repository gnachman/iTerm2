//
//  PrefsFieldEditorTests.swift
//  ModernTests
//
//  The classic Settings window's field editor: its “Reset to …” context menu item.
//

import XCTest
@testable import iTerm2SharedARC

final class PrefsFieldEditorTests: XCTestCase {
    private final class Spy: NSObject, NSTextFieldDelegate {
        var changes = 0
        func controlTextDidChange(_ obj: Notification) {
            changes += 1
        }
    }

    /// Choosing “Reset to …” replaces what's being edited and tells the field's delegate, which
    /// stores it, as typing does.
    func testResetTellsTheFieldsDelegate() throws {
        let editorClass = try XCTUnwrap(NSClassFromString("iTermPrefsFieldEditor") as? NSTextView.Type)
        let editor = editorClass.init(frame: NSRect(x: 0, y: 0, width: 200, height: 20))
        let field = NSTextField(string: "foo")
        let spy = Spy()
        field.delegate = spy
        editor.string = "foo"
        // As AppKit sets it while the field is edited (Swift doesn't know NSTextField is one).
        editor.perform(NSSelectorFromString("setDelegate:"), with: field)
        let item = NSMenuItem(title: "Reset", action: nil, keyEquivalent: "")
        item.representedObject = ""
        editor.perform(NSSelectorFromString("resetPrefToDefaultValue:"), with: item)
        XCTAssertEqual(editor.string, "")
        XCTAssertEqual(spy.changes, 1)
    }
}
