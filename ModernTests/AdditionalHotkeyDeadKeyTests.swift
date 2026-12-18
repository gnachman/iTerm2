//
//  AdditionalHotkeyDeadKeyTests.swift
//  ModernTests
//
//  A dead key waits for the next letter to put an accent on it. When it is pressed with a modifier,
//  its event can have characters but no charactersIgnoringModifiers: on a German keyboard, Option
//  and the ` key give an apostrophe, while the ` key alone gives nothing. These tests check that
//  such a key works as an additional hotkey of a hotkey window.
//

import XCTest
@testable import iTerm2SharedARC

@MainActor
final class AdditionalHotkeyDeadKeyTests: XCTestCase {
    /// Keeps what the window controller passes to beginSheet instead of showing the sheet, so that a
    /// test can close the sheet without waiting for an animation or putting a window on the screen.
    private final class SheetParent: NSWindow {
        private(set) var capturedSheet: NSWindow?
        private var capturedCompletion: ((NSApplication.ModalResponse) -> Void)?

        override func beginSheet(_ sheetWindow: NSWindow,
                                 completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
            capturedSheet = sheetWindow
            capturedCompletion = handler
        }

        func closeSheet() throws {
            let completion = try XCTUnwrap(capturedCompletion)
            capturedCompletion = nil
            completion(.OK)
        }
    }

    private static let deadKeyCode: UInt16 = 50
    private static let otherDeadKeyCode: UInt16 = 24

    private func keyDown(keyCode: UInt16,
                         characters: String,
                         charactersIgnoringModifiers: String) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: [.option],
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: characters,
                                              charactersIgnoringModifiers: charactersIgnoringModifiers,
                                              isARepeat: false,
                                              keyCode: keyCode))
    }

    private func deadKeyDown(keyCode: UInt16 = deadKeyCode) throws -> NSEvent {
        return try keyDown(keyCode: keyCode, characters: "'", charactersIgnoringModifiers: "")
    }

    private func value<T>(_ key: String, of object: NSObject) throws -> T {
        return try XCTUnwrap(object.value(forKey: key) as? T)
    }

    /// Opens the Additional Hotkeys sheet, adds one row for each element of `events`, sends the row
    /// its event (nil leaves the row as it was added), and closes the sheet.
    private func editAdditionalHotkeys(of model: iTermHotkeyPreferencesModel,
                                       addingRowsFor events: [NSEvent?]) throws {
        let controller = iTermHotkeyPreferencesWindowController()
        controller.model = model
        let parent = SheetParent(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                 styleMask: [.borderless],
                                 backing: .buffered,
                                 defer: true)
        parent.isReleasedWhenClosed = false
        var completed = false
        controller.editAdditionalHotKeys(in: parent) {
            completed = true
        }
        XCTAssertNotNil(parent.capturedSheet)
        let tableView: NSTableView = try value("_tableView", of: controller)
        for event in events {
            controller.perform(NSSelectorFromString("addAdditionalShortcut:"), with: nil)
            guard let event else {
                continue
            }
            let cell = try XCTUnwrap(tableView.view(atColumn: 0,
                                                    row: tableView.numberOfRows - 1,
                                                    makeIfNecessary: true))
            let input: iTermShortcutInputView = try value("_shortcut", of: cell)
            let delegate = try XCTUnwrap(cell as? iTermShortcutInputViewDelegate)
            delegate.shortcutInputView(input, didReceiveKeyPress: event)
        }
        try parent.closeSheet()
        XCTAssertTrue(completed)
    }

    // MARK: - Closing the sheet

    func testADeadKeyIsKeptWhenTheSheetCloses() throws {
        let model = iTermHotkeyPreferencesModel()
        let event = try deadKeyDown()
        try editAdditionalHotkeys(of: model, addingRowsFor: [event])

        XCTAssertEqual(model.alternateShortcuts?.map { $0.keyCode }, [UInt(Self.deadKeyCode)])

        // The profile stores the model's dictionary, and the hotkeys to register are read from it.
        let profile = try XCTUnwrap(model.dictionaryValue)
        let shortcuts = try XCTUnwrap(iTermShortcut.shortcuts(forProfile: profile))
        XCTAssertEqual(shortcuts.count, 1)
        XCTAssertEqual(shortcuts.first?.isAssigned, true)
        XCTAssertEqual(shortcuts.first?.eventIsShortcutPress(event), true)

        // The sheet reads the stored additional hotkeys when it is opened again.
        let reopened = iTermHotkeyPreferencesModel()
        reopened.alternateShortcutDictionaries = model.alternateShortcutDictionaries
        try editAdditionalHotkeys(of: reopened, addingRowsFor: [])
        XCTAssertEqual(reopened.alternateShortcuts, model.alternateShortcuts)
        XCTAssertEqual(reopened.alternateShortcuts?.count, 1)
    }

    func testARowThatWasNeverRecordedIsDroppedWhenTheSheetCloses() throws {
        let model = iTermHotkeyPreferencesModel()
        try editAdditionalHotkeys(of: model, addingRowsFor: [nil])
        XCTAssertEqual(model.alternateShortcuts, [])
    }

    func testOnlyRecordedRowsAreKeptAndTheyStayInOrder() throws {
        let model = iTermHotkeyPreferencesModel()
        try editAdditionalHotkeys(of: model,
                                  addingRowsFor: [nil,
                                                  try deadKeyDown(),
                                                  nil,
                                                  try keyDown(keyCode: 17,
                                                              characters: "†",
                                                              charactersIgnoringModifiers: "t")])
        XCTAssertEqual(model.alternateShortcuts?.map { $0.keyCode }, [UInt(Self.deadKeyCode), 17])
    }

    // MARK: - Showing a stored shortcut

    // The sheet shows a stored shortcut by its stringValue. With no charactersIgnoringModifiers, the
    // key code is the only thing that names the key.
    func testAStoredDeadKeyIsShownAsItWasWhenItWasRecorded() throws {
        let recorded = iTermShortcut(event: try deadKeyDown())
        let stored = try XCTUnwrap(iTermShortcut(dictionary: recorded.dictionaryValue))
        XCTAssertEqual(stored.stringValue, recorded.stringValue)

        // A row of the sheet fills in the shortcut it already has.
        let row = iTermShortcut()
        row.setFrom(try deadKeyDown())
        XCTAssertEqual(row.stringValue, recorded.stringValue)
    }

    // MARK: - Comparing with other profiles' hotkeys

    func testADeadKeyThatAnotherProfileUsesIsADuplicate() throws {
        let event = try deadKeyDown()
        let inUse = NSDictionary.descriptor(withKeyCode: UInt(event.keyCode), modifiers: [.option])
        let objectValue = iTermAdditionalHotKeyObjectValue.objectValue(shortcut: iTermShortcut(event: event),
                                                                       inUseDescriptors: [inUse])
        XCTAssertTrue(objectValue.isDuplicate)

        objectValue.shortcut = iTermShortcut(event: try deadKeyDown(keyCode: Self.otherDeadKeyCode))
        XCTAssertFalse(objectValue.isDuplicate)
    }

    func testAShortcutThatWasNeverRecordedHasNoDescriptor() {
        XCTAssertNil(iTermShortcut().descriptor)
    }
}
