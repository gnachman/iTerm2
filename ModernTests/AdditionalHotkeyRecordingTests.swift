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

/// The fields of both settings windows that record the hotkey for all windows, the Open Quickly
/// hotkey and the leader. A key that is commonly used for something else must be confirmed, and
/// these tests check that canceling the confirmation leaves each field showing what is stored.
@MainActor
final class SettingsHotkeyRecordingTests: XCTestCase {
    /// Answers each confirmation with Cancel in place of the user, and counts them.
    private final class CancelingAnswerer: NSObject, iTermWarningHandler {
        private(set) var count = 0

        func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
            count += 1
            return .alertSecondButtonReturn
        }
    }

    /// The settings these tests change, so that tearDown can put back what was stored.
    private static let preferenceKeys = [kPreferenceKeyHotkeyEnabled,
                                         kPreferenceKeyHotkeyCharacter,
                                         kPreferenceKeyHotKeyCode,
                                         kPreferenceKeyHotkeyModifiers,
                                         kPreferenceKeyOpenQuicklyHotkeyCharacter,
                                         kPreferenceKeyOpenQuicklyHotKeyCode,
                                         kPreferenceKeyOpenQuicklyHotkeyModifiers]

    private let answerer = CancelingAnswerer()
    private var savedPreferences = [String: Any]()
    private var savedLeader: iTermKeystroke?
    private var windows = [NSWindow]()
    private var keepAlive = [AnyObject]()

    override func setUp() {
        super.setUp()
        // Read the stored values, not iTermPreferences, which fills in defaults, so that tearDown
        // can remove a key that was unset.
        for key in Self.preferenceKeys {
            savedPreferences[key] = iTermUserDefaults.userDefaults().object(forKey: key)
        }
        savedLeader = iTermKeyMappings.leader
        iTermWarning.setWarningHandler(answerer)
    }

    override func tearDown() {
        iTermWarning.setWarningHandler(nil)
        for window in windows {
            window.contentView = nil
            window.close()
        }
        windows = []
        keepAlive = []
        for key in Self.preferenceKeys {
            iTermPreferences.setObject(savedPreferences[key], forKey: key)
        }
        iTermKeyMappings.leader = savedLeader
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

    /// The stored key, which needs no confirmation because it is pressed with Control.
    private func controlOptionJ() throws -> NSEvent {
        return try keyDown(keyCode: kVK_ANSI_J, character: "j", modifiers: [.control, .option])
    }

    /// A key that must be confirmed, because Option and a letter usually enter a character.
    private func optionT() throws -> NSEvent {
        return try keyDown(keyCode: kVK_ANSI_T, character: "t", modifiers: [.option])
    }

    private static let storedCharacter = Int(UInt8(ascii: "j"))
    private static let storedModifiers = Int(NSEvent.ModifierFlags([.control, .option]).rawValue)

    /// Stores Control-Option-J as the hotkey for all windows, as the Open Quickly hotkey and as
    /// the leader, and turns the hotkey for all windows on so that its field can be clicked.
    private func storeHotkeys() throws {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyHotkeyEnabled)
        for (character, code, modifiers) in [(kPreferenceKeyHotkeyCharacter, kPreferenceKeyHotKeyCode, kPreferenceKeyHotkeyModifiers),
                                             (kPreferenceKeyOpenQuicklyHotkeyCharacter, kPreferenceKeyOpenQuicklyHotKeyCode, kPreferenceKeyOpenQuicklyHotkeyModifiers)] {
            iTermPreferences.setInt(Int32(Self.storedCharacter), forKey: character)
            iTermPreferences.setInt(Int32(kVK_ANSI_J), forKey: code)
            iTermPreferences.setInt(Int32(Self.storedModifiers), forKey: modifiers)
        }
        iTermKeyMappings.leader = iTermKeystroke.withEvent(try controlOptionJ())
    }

    private func makeWindow(contentView: NSView) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 785, height: 900),
                              styleMask: [.titled],
                              backing: .buffered,
                              defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = contentView
        windows.append(window)
        return window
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

    /// Records Option-T, answers Cancel, and checks that the field still shows the text it showed
    /// before, which must not be empty.
    private func checkCancelingKeepsTheText(of input: iTermShortcutInputView,
                                            file: StaticString = #filePath,
                                            line: UInt = #line) throws {
        let original = input.stringValue ?? ""
        XCTAssertFalse(original.isEmpty, "The field shows the stored hotkey", file: file, line: line)
        try startRecording(in: input)
        input.handleShortcutEvent(try optionT())
        XCTAssertEqual(answerer.count, 1, file: file, line: line)
        XCTAssertFalse(try XCTUnwrap(input.window).firstResponder === input, file: file, line: line)
        XCTAssertEqual(input.stringValue ?? "", original, file: file, line: line)
    }

    /// Clicks the clear button while the view waits for a key, then records Option-T and answers
    /// Cancel. Nothing is stored from then on, so the field must stay empty.
    private func checkCancelingAfterClearingLeavesTheFieldEmpty(_ input: iTermShortcutInputView,
                                                               file: StaticString = #filePath,
                                                               line: UInt = #line) throws {
        try startRecording(in: input)
        input.perform(NSSelectorFromString("clear:"), with: nil)
        input.handleShortcutEvent(try optionT())
        XCTAssertEqual(answerer.count, 1, file: file, line: line)
        XCTAssertEqual(input.stringValue ?? "", "", file: file, line: line)
    }

    private func storedLeader() -> String? {
        return iTermKeyMappings.leader?.serialized
    }

    private func storedHotkey(_ character: String, _ code: String, _ modifiers: String) -> [Int] {
        return [character, code, modifiers].map { Int(iTermPreferences.int(forKey: $0)) }
    }

    private var storedHotkeyForAllWindows: [Int] {
        storedHotkey(kPreferenceKeyHotkeyCharacter, kPreferenceKeyHotKeyCode, kPreferenceKeyHotkeyModifiers)
    }

    private var storedOpenQuicklyHotkey: [Int] {
        storedHotkey(kPreferenceKeyOpenQuicklyHotkeyCharacter, kPreferenceKeyOpenQuicklyHotKeyCode, kPreferenceKeyOpenQuicklyHotkeyModifiers)
    }

    private let expectedStoredHotkey = [SettingsHotkeyRecordingTests.storedCharacter, kVK_ANSI_J, SettingsHotkeyRecordingTests.storedModifiers]

    // MARK: - The new Settings window

    /// Renders Keys › Hotkey with Control-Option-J stored for both of its hotkeys.
    private func newHotkeyPage() -> (SettingsForm, FakeSettingsConditionContext) {
        let context = FakeSettingsConditionContext()
        context.values[SettingReference(GlobalKey<Bool>.hotkey)] = true
        for (character, code, modifiers) in [(GlobalKey<Int>.hotkeyChar, GlobalKey<Int>.hotkeyCode, GlobalKey<Int>.hotkeyModifiers),
                                             (.openQuicklyHotkeyChar, .openQuicklyHotkeyCode, .openQuicklyHotkeyModifiers)] {
            context.values[SettingReference(character)] = Self.storedCharacter
            context.values[SettingReference(code)] = kVK_ANSI_J
            context.values[SettingReference(modifiers)] = Self.storedModifiers
        }
        let form = SettingsFormRenderer(context: context).render(KeysHotkeyPage().define())
        _ = makeWindow(contentView: form.view)
        form.refresh(in: context)
        return (form, context)
    }

    private func newRecorder(_ form: SettingsForm, _ identifier: String) throws -> iTermShortcutInputView {
        return try XCTUnwrap(form.control(forNodeIdentifier: identifier) as? HotkeyRecorderField).input
    }

    private func storedValues(_ context: FakeSettingsConditionContext, _ keys: [GlobalKey<Int>]) -> [Int?] {
        return keys.map { context.values[SettingReference($0)] as? Int }
    }

    func testNewWindowCancelingKeepsShowingTheHotkeyForAllWindows() throws {
        let (form, context) = newHotkeyPage()
        try checkCancelingKeepsTheText(of: try newRecorder(form, "keys.hotkey.shortcut"))
        XCTAssertEqual(storedValues(context, [.hotkeyChar, .hotkeyCode, .hotkeyModifiers]), expectedStoredHotkey)
    }

    func testNewWindowCancelingKeepsShowingTheOpenQuicklyHotkey() throws {
        let (form, context) = newHotkeyPage()
        try checkCancelingKeepsTheText(of: try newRecorder(form, "keys.hotkey.openQuickly"))
        XCTAssertEqual(storedValues(context, [.openQuicklyHotkeyChar, .openQuicklyHotkeyCode, .openQuicklyHotkeyModifiers]),
                       expectedStoredHotkey)
    }

    /// Shows Keys › Key Bindings, whose leader field reads the stored leader.
    private func newLeaderField() throws -> iTermShortcutInputView {
        let controller = SettingsPageViewController(page: KeysKeyBindingsPage())
        keepAlive.append(controller)
        let window = makeWindow(contentView: controller.view)
        window.layoutIfNeeded()
        return try XCTUnwrap(controller.form?.control(forNodeIdentifier: "keys.leader") as? LeaderField).input
    }

    func testNewWindowCancelingKeepsShowingTheLeader() throws {
        try storeHotkeys()
        let leader = storedLeader()
        try checkCancelingKeepsTheText(of: try newLeaderField())
        XCTAssertEqual(storedLeader(), leader)
    }

    func testNewWindowCancelingAfterClearingTheLeaderLeavesItEmpty() throws {
        try storeHotkeys()
        try checkCancelingAfterClearingLeavesTheFieldEmpty(try newLeaderField())
        XCTAssertNil(storedLeader())
    }

    // MARK: - The classic settings window

    /// Loads a classic settings window of its own, which reads the stored values when it loads,
    /// and returns its Keys pane. The window is never shown.
    private func classicKeysPane() throws -> NSViewController {
        let panel = PreferencePanel(profileModel: ProfileModel.sharedInstance(), editCurrentSessionMode: false)
        keepAlive.append(panel)
        _ = panel.window
        return try XCTUnwrap(panel.value(forKey: "_keysViewController") as? NSViewController)
    }

    /// Selects the tab that holds `view`, and the tabs inside it that do, so that the view is in
    /// the window and can become its first responder.
    private func reveal(_ view: NSView, in tabView: NSTabView) {
        for item in tabView.tabViewItems {
            guard let itemView = item.view, contains(itemView, view) else {
                continue
            }
            tabView.selectTabViewItem(item)
            for inner in tabViews(in: itemView) {
                reveal(view, in: inner)
            }
            return
        }
    }

    /// Whether `descendant` is in the tree of `view`, counting the views of tab items that are
    /// not selected, which are not in their tab view's subviews.
    private func contains(_ view: NSView, _ descendant: NSView) -> Bool {
        if view === descendant {
            return true
        }
        if let tabView = view as? NSTabView {
            return tabView.tabViewItems.contains { item in
                item.view.map { contains($0, descendant) } ?? false
            }
        }
        return view.subviews.contains { contains($0, descendant) }
    }

    private func tabViews(in view: NSView) -> [NSTabView] {
        if let tabView = view as? NSTabView {
            return [tabView]
        }
        return view.subviews.flatMap { tabViews(in: $0) }
    }

    private func classicField(_ outlet: String, in pane: NSViewController) throws -> iTermShortcutInputView {
        let field = try XCTUnwrap(pane.value(forKey: outlet) as? iTermShortcutInputView)
        let panel = try XCTUnwrap(pane.value(forKey: "preferencePanel") as? PreferencePanel)
        let tabView = try XCTUnwrap(panel.value(forKey: "_tabView") as? NSTabView)
        // Selecting a tab would otherwise resize the window to fit it.
        tabView.delegate = nil
        reveal(field, in: tabView)
        XCTAssertNotNil(field.window, "\(outlet) is in the window")
        return field
    }

    func testClassicWindowCancelingKeepsShowingTheHotkeyForAllWindows() throws {
        try storeHotkeys()
        let pane = try classicKeysPane()
        try checkCancelingKeepsTheText(of: try classicField("_hotkeyField", in: pane))
        XCTAssertEqual(storedHotkeyForAllWindows, expectedStoredHotkey)
    }

    func testClassicWindowCancelingKeepsShowingTheOpenQuicklyHotkey() throws {
        try storeHotkeys()
        let pane = try classicKeysPane()
        try checkCancelingKeepsTheText(of: try classicField("_openQuicklyHotkeyField", in: pane))
        XCTAssertEqual(storedOpenQuicklyHotkey, expectedStoredHotkey)
    }

    func testClassicWindowCancelingKeepsShowingTheLeader() throws {
        try storeHotkeys()
        let leader = storedLeader()
        let pane = try classicKeysPane()
        try checkCancelingKeepsTheText(of: try classicField("_leader", in: pane))
        XCTAssertEqual(storedLeader(), leader)
    }

    func testClassicWindowCancelingAfterClearingTheLeaderLeavesItEmpty() throws {
        try storeHotkeys()
        let pane = try classicKeysPane()
        try checkCancelingAfterClearingLeavesTheFieldEmpty(try classicField("_leader", in: pane))
        XCTAssertNil(storedLeader())
    }
}
