//
//  AdditionalHotkeyRecordingTests.swift
//  ModernTests
//
//  The sheet of a hotkey window's additional hotkeys has a row for each hotkey. A click on the row
//  starts recording, and a key that is commonly used for something else must be confirmed. These
//  tests check that after each way of recording the row shows the hotkey that is stored.
//

import Carbon.HIToolbox
import XCTest
@testable import iTerm2SharedARC

@MainActor
final class AdditionalHotkeyRecordingTests: XCTestCase {
    /// Keeps what the window controller passes to beginSheet instead of showing the sheet, so that a
    /// test can close the sheet without waiting for an animation or putting a window on the screen.
    private final class SheetParent: NSWindow {
        private var capturedCompletion: ((NSApplication.ModalResponse) -> Void)?

        override func beginSheet(_ sheetWindow: NSWindow,
                                 completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
            capturedCompletion = handler
        }

        func closeSheet() throws {
            let completion = try XCTUnwrap(capturedCompletion)
            capturedCompletion = nil
            completion(.OK)
        }
    }

    /// Answers each confirmation in place of the user, and counts them.
    private final class ConfirmationAnswerer: NSObject, iTermWarningHandler {
        static let confirm = NSApplication.ModalResponse.alertFirstButtonReturn
        static let cancel = NSApplication.ModalResponse.alertSecondButtonReturn

        var answer = ConfirmationAnswerer.cancel
        private(set) var count = 0

        func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
            count += 1
            return answer
        }
    }

    private let answerer = ConfirmationAnswerer()
    private var model: iTermHotkeyPreferencesModel!
    private var controller: iTermHotkeyPreferencesWindowController!
    private var parent: SheetParent!

    override func setUp() {
        super.setUp()
        iTermWarning.setWarningHandler(answerer)
    }

    override func tearDown() {
        iTermWarning.setWarningHandler(nil)
        parent = nil
        controller = nil
        model = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func keyDown(keyCode: Int, character: String, modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: modifiers,
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: character,
                                              charactersIgnoringModifiers: character,
                                              isARepeat: false,
                                              keyCode: UInt16(keyCode)))
    }

    /// A key that needs no confirmation, because it is pressed with Control.
    private func controlJ() throws -> NSEvent {
        return try keyDown(keyCode: kVK_ANSI_J, character: "j", modifiers: [.control, .option])
    }

    /// Another key that needs no confirmation.
    private func controlK() throws -> NSEvent {
        return try keyDown(keyCode: kVK_ANSI_K, character: "k", modifiers: [.control, .option])
    }

    /// A key that must be confirmed, because Option and a letter usually enter a character.
    private func optionT() throws -> NSEvent {
        return try keyDown(keyCode: kVK_ANSI_T, character: "t", modifiers: [.option])
    }

    private func value<T>(_ key: String, of object: NSObject) throws -> T {
        return try XCTUnwrap(object.value(forKey: key) as? T)
    }

    /// Opens the Additional Hotkeys sheet with one hotkey for each element of `events`.
    private func openSheet(storing events: [NSEvent]) {
        model = iTermHotkeyPreferencesModel()
        model.alternateShortcuts = events.map { iTermShortcut(event: $0) }
        controller = iTermHotkeyPreferencesWindowController()
        controller.model = model
        parent = SheetParent(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                             styleMask: [.borderless],
                             backing: .buffered,
                             defer: true)
        parent.isReleasedWhenClosed = false
        controller.editAdditionalHotKeys(in: parent) {}
    }

    private func inputView(row: Int) throws -> iTermShortcutInputView {
        let tableView: NSTableView = try value("_tableView", of: controller)
        let cell = try XCTUnwrap(tableView.view(atColumn: 0, row: row, makeIfNecessary: true))
        return try value("_shortcut", of: cell)
    }

    /// Clicks the view, which makes it wait for a key.
    private func startRecording(in input: iTermShortcutInputView) throws {
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseUp,
                                                     location: .zero,
                                                     modifierFlags: [],
                                                     timestamp: 0,
                                                     windowNumber: 0,
                                                     context: nil,
                                                     eventNumber: 0,
                                                     clickCount: 1,
                                                     pressure: 0))
        input.mouseUp(with: click)
        XCTAssertTrue(try XCTUnwrap(input.window).firstResponder === input)
    }

    private func record(_ event: NSEvent, in input: iTermShortcutInputView) throws {
        try startRecording(in: input)
        input.handleShortcutEvent(event)
        XCTAssertFalse(try XCTUnwrap(input.window).firstResponder === input)
    }

    private func storedKeyCodesAfterClosingSheet() throws -> [Int] {
        try parent.closeSheet()
        return try XCTUnwrap(model.alternateShortcuts).map { Int($0.keyCode) }
    }

    // MARK: - Canceling

    func testCancelingKeepsShowingTheStoredHotkey() throws {
        openSheet(storing: [try controlJ(), try controlK()])
        let input = try inputView(row: 0)
        let original = iTermShortcut(event: try controlJ()).stringValue
        XCTAssertEqual(input.stringValue, original)

        // A second cancellation starts from what the first one left.
        for count in 1...2 {
            try record(try optionT(), in: input)
            XCTAssertEqual(answerer.count, count)
            XCTAssertEqual(input.stringValue, original)
        }

        XCTAssertEqual(try storedKeyCodesAfterClosingSheet(), [kVK_ANSI_J, kVK_ANSI_K])
    }

    func testCancelingAfterRecordingAnotherKeyShowsThatKey() throws {
        openSheet(storing: [try controlJ()])
        let input = try inputView(row: 0)
        try record(try controlK(), in: input)
        XCTAssertEqual(answerer.count, 0)

        try record(try optionT(), in: input)
        XCTAssertEqual(answerer.count, 1)
        XCTAssertEqual(input.stringValue, iTermShortcut(event: try controlK()).stringValue)
        XCTAssertEqual(try storedKeyCodesAfterClosingSheet(), [kVK_ANSI_K])
    }

    func testCancelingInARowThatWasNeverRecordedLeavesItEmpty() throws {
        openSheet(storing: [])
        controller.perform(NSSelectorFromString("addAdditionalShortcut:"), with: nil)
        let input = try inputView(row: 0)
        try record(try optionT(), in: input)
        XCTAssertEqual(answerer.count, 1)
        XCTAssertEqual(input.stringValue ?? "", "")
        XCTAssertEqual(try storedKeyCodesAfterClosingSheet(), [])
    }

    // The clear button can be clicked while its row waits for a key. The stored hotkey is gone from
    // then on, so canceling must not bring its text back.
    func testCancelingAfterClearingWhileRecordingLeavesTheRowEmpty() throws {
        openSheet(storing: [try controlJ()])
        let input = try inputView(row: 0)
        try startRecording(in: input)
        input.perform(NSSelectorFromString("clear:"), with: nil)
        input.handleShortcutEvent(try optionT())
        XCTAssertEqual(answerer.count, 1)
        XCTAssertEqual(input.stringValue ?? "", "")
        XCTAssertEqual(try storedKeyCodesAfterClosingSheet(), [])
    }

    // MARK: - Confirming

    func testConfirmingReplacesOnlyTheHotkeyOfTheRow() throws {
        answerer.answer = ConfirmationAnswerer.confirm
        openSheet(storing: [try controlJ(), try controlK()])
        let input = try inputView(row: 0)
        try record(try optionT(), in: input)
        XCTAssertEqual(answerer.count, 1)
        XCTAssertEqual(input.stringValue, iTermShortcut(event: try optionT()).stringValue)
        XCTAssertEqual(try inputView(row: 1).stringValue, iTermShortcut(event: try controlK()).stringValue)
        XCTAssertEqual(try storedKeyCodesAfterClosingSheet(), [kVK_ANSI_T, kVK_ANSI_K])
    }
}
