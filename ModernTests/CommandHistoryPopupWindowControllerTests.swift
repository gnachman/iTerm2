//
//  CommandHistoryPopupWindowControllerTests.swift
//  ModernTests
//
//  Characterization tests for the command history popup
//  (CommandHistoryPopupWindowController) and its rows
//  (CommandHistoryPopupEntry): how loaded history becomes rows, what each
//  column shows, what choosing or previewing a row inserts, the footer of
//  the autocomplete popup, and which keys go back to the session.
//
//  The popups are made from the real nib but never shown. Their delegate
//  records what the popup tells it. History entries come from an empty
//  in-memory store with the app's shell history model, so they are the
//  classes the history controller returns.
//
//  Some behavior depends on the application's current event: whether it is
//  a key-down, and its modifier keys. A test makes an event current by
//  posting it to the front of the event queue and taking it off again, which
//  is what makes it NSApp.currentEvent; nothing dispatches it.
//

import AppKit
import CoreData
import XCTest
@testable import iTerm2SharedARC

// A popup delegate that records each call the popup makes and answers the
// rest with neutral values.
private final class RecordingPopupDelegate: NSObject, PopupDelegate {
    struct HandledSelector: Equatable {
        var selector: String
        var string: String?
        var currentValue: String?
    }

    // What popupTypedCommand returns: what is typed at the prompt now.
    var typedCommand: String?
    var insertedTexts: [String?] = []
    var previews: [String?] = []
    var keyDownCodes: [UInt16?] = []
    var handledSelectors: [HandledSelector] = []
    var closeCount = 0

    func popupScreenVisibleFrame() -> NSRect {
        // Large enough that the popup always fits below the cursor, so it
        // never flips above it and its rows stay in model order.
        return NSRect(x: -10_000, y: -10_000, width: 20_000, height: 20_000)
    }

    func popupVT100Screen() -> VT100Screen! {
        return nil
    }

    func popupPresenter() -> iTermPopupWindowPresenter! {
        return nil
    }

    func popupPreview(_ text: String!) {
        previews.append(text)
    }

    func popupInsertText(_ text: String!, popup popupWindowController: iTermPopupWindowController!) {
        insertedTexts.append(text)
    }

    // Records the key code of a key event, and nil for any other event,
    // whose keyCode raises.
    func popupKeyDown(_ event: NSEvent!) {
        guard let event, event.type == .keyDown || event.type == .keyUp else {
            keyDownCodes.append(nil)
            return
        }
        keyDownCodes.append(event.keyCode)
    }

    func popupHandle(_ selector: Selector!, string: String!, currentValue: String!) -> Bool {
        handledSelectors.append(HandledSelector(selector: selector.map { NSStringFromSelector($0) } ?? "",
                                                string: string,
                                                currentValue: currentValue))
        return false
    }

    func popupWillClose(_ popup: iTermPopupWindowController!) {
        closeCount += 1
    }

    func popupWindowIsInFloatingHotkeyWindow() -> Bool {
        return false
    }

    func popupIsSearching(_ searching: Bool) {
    }

    func popupShouldTakePrefixFromScreen() -> Bool {
        return false
    }

    func popupWords(beforeInsertionPoint count: Int32) -> [String]! {
        return []
    }

    func popupWindowShouldAvoidChangingWindowOrderOnClose() -> Bool {
        return false
    }

    func popupTypedCommand() -> String! {
        return typedCommand
    }
}

final class CommandHistoryPopupWindowControllerTests: XCTestCase {
    private var popups: [CommandHistoryPopupWindowController] = []
    // The popup holds its delegate without retaining it.
    private var delegates: [RecordingPopupDelegate] = []
    private var historyContext: NSManagedObjectContext?

    override func tearDown() {
        for popup in popups {
            popup.delegate = nil
            popup.shutdown()
        }
        popups = []
        delegates = []
        historyContext = nil
        // Leave a current event that is neither a key-down nor modified, so
        // later tests do not see the key events made here.
        makeCurrent(applicationDefinedEvent(), mask: .applicationDefined)
        super.tearDown()
    }

    // MARK: - Helpers

    private func makePopup(autocomplete: Bool,
                           file: StaticString = #filePath,
                           line: UInt = #line) throws -> CommandHistoryPopupWindowController {
        let popup = try XCTUnwrap(CommandHistoryPopupWindowController(forAutoComplete: autocomplete),
                                  file: file, line: line)
        popups.append(popup)
        return popup
    }

    @discardableResult
    private func attachDelegate(to popup: CommandHistoryPopupWindowController,
                                typedCommand: String? = nil) -> RecordingPopupDelegate {
        let delegate = RecordingPopupDelegate()
        delegate.typedCommand = typedCommand
        delegates.append(delegate)
        popup.delegate = delegate
        return delegate
    }

    private func context() throws -> NSManagedObjectContext {
        if let historyContext {
            return historyContext
        }
        let url = try XCTUnwrap(Bundle(for: iTermShellHistoryController.self).url(forResource: "Model",
                                                                                   withExtension: "momd"))
        let model = try XCTUnwrap(NSManagedObjectModel(contentsOf: url))
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        try coordinator.addPersistentStore(ofType: NSInMemoryStoreType, configurationName: nil, at: nil, options: nil)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        historyContext = context
        return context
    }

    // One use of a command, as the history controller returns uses.
    private func makeUse(_ command: String?, time: NSNumber?) throws -> iTermCommandHistoryCommandUseMO {
        let object = NSEntityDescription.insertNewObject(forEntityName: "CommandHistoryCommandUse",
                                                         into: try context())
        let use = try XCTUnwrap(object as? iTermCommandHistoryCommandUseMO)
        use.command = command
        use.time = time
        return use
    }

    // A command's history entry, as the history controller returns entries.
    private func makeEntry(_ command: String?, timeOfLastUse: NSNumber?) throws -> iTermCommandHistoryEntryMO {
        let object = NSEntityDescription.insertNewObject(forEntityName: "CommandHistoryEntry",
                                                         into: try context())
        let entry = try XCTUnwrap(object as? iTermCommandHistoryEntryMO)
        entry.command = command
        entry.timeOfLastUse = timeOfLastUse
        return entry
    }

    private func rows(_ popup: CommandHistoryPopupWindowController,
                      file: StaticString = #filePath,
                      line: UInt = #line) throws -> [CommandHistoryPopupEntry] {
        let model = try XCTUnwrap(popup.unfilteredModel(), file: file, line: line)
        return try (0..<model.count).map {
            try XCTUnwrap(model.object(at: $0) as? CommandHistoryPopupEntry, file: file, line: line)
        }
    }

    private func table(_ popup: CommandHistoryPopupWindowController,
                       file: StaticString = #filePath,
                       line: UInt = #line) throws -> NSTableView {
        return try XCTUnwrap(popup.value(forKey: "_tableView") as? NSTableView, file: file, line: line)
    }

    private func column(_ identifier: String, of popup: CommandHistoryPopupWindowController) throws -> NSTableColumn {
        return try XCTUnwrap(try table(popup).tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(identifier)))
    }

    // The popup's private -insertableString: what choosing the selected row
    // would insert, or nil for nothing.
    private func insertableString(_ popup: CommandHistoryPopupWindowController) -> String? {
        return popup.perform(NSSelectorFromString("insertableString"))?.takeUnretainedValue() as? String
    }

    // The popup's private -footerString.
    private func footerString(_ popup: CommandHistoryPopupWindowController) -> String? {
        return popup.perform(NSSelectorFromString("footerString"))?.takeUnretainedValue() as? String
    }

    private var expectedFooter: String {
        return Bundle.main.localizedString(forKey: "CommandHistoryPopup.Footer",
                                           value: "Press ⇧⏎ or ⌥⏎ to send command.",
                                           table: nil)
    }

    private func labels(in view: NSView?) -> [String] {
        guard let view else {
            return []
        }
        let own = (view as? NSTextField).map { [$0.stringValue] } ?? []
        return own + view.subviews.flatMap { labels(in: $0) }
    }

    private func keyDownEvent(keyCode: UInt16,
                              characters: String,
                              modifiers: NSEvent.ModifierFlags = []) -> NSEvent {
        return NSEvent.keyEvent(with: .keyDown,
                                location: .zero,
                                modifierFlags: modifiers,
                                timestamp: 0,
                                windowNumber: 0,
                                context: nil,
                                characters: characters,
                                charactersIgnoringModifiers: characters,
                                isARepeat: false,
                                keyCode: keyCode)!
    }

    private func applicationDefinedEvent() -> NSEvent {
        return NSEvent.otherEvent(with: .applicationDefined,
                                  location: .zero,
                                  modifierFlags: [],
                                  timestamp: 0,
                                  windowNumber: 0,
                                  context: nil,
                                  subtype: 0,
                                  data1: 0,
                                  data2: 0)!
    }

    // Makes the event NSApp.currentEvent by posting it to the front of the
    // queue and taking it off again without dispatching it.
    private func makeCurrent(_ event: NSEvent,
                             mask: NSEvent.EventTypeMask,
                             file: StaticString = #filePath,
                             line: UInt = #line) {
        NSApp.postEvent(event, atStart: true)
        let taken = NSApp.nextEvent(matching: mask, until: .distantPast, inMode: .eventTracking, dequeue: true)
        XCTAssertEqual(taken?.type, event.type, file: file, line: line)
        XCTAssertEqual(NSApp.currentEvent?.type, event.type, file: file, line: line)
        XCTAssertEqual(NSApp.currentEvent?.modifierFlags.intersection(.deviceIndependentFlagsMask),
                       event.modifierFlags.intersection(.deviceIndependentFlagsMask),
                       file: file, line: line)
    }

    private func makeReturnKeyDownCurrent(modifiers: NSEvent.ModifierFlags) {
        makeCurrent(keyDownEvent(keyCode: 36, characters: "\r", modifiers: modifiers), mask: .keyDown)
    }

    private let leftArrowKeyCode: UInt16 = 123
    private let rightArrowKeyCode: UInt16 = 124

    private func makeArrowKeyDownCurrent(_ keyCode: UInt16) {
        let characters = keyCode == leftArrowKeyCode ? "\u{F702}" : "\u{F703}"
        makeCurrent(keyDownEvent(keyCode: keyCode, characters: characters, modifiers: [.function, .numericPad]),
                    mask: .keyDown)
    }

    // A popup with one row, “git status”, loaded while “gi” was typed.
    private func popupWithGitStatus(autocomplete: Bool,
                                    typedCommand: String?) throws -> (CommandHistoryPopupWindowController,
                                                                      RecordingPopupDelegate) {
        let popup = try makePopup(autocomplete: autocomplete)
        let delegate = attachDelegate(to: popup, typedCommand: typedCommand)
        popup.loadCommands([try makeUse("git status", time: 100)], partialCommand: "gi", sortChronologically: false)
        XCTAssertEqual(try table(popup).selectedRow, 0)
        delegate.previews = []
        return (popup, delegate)
    }

    // MARK: - Rows

    func testEntryCopiesItsCommand() {
        let entry = CommandHistoryPopupEntry()
        let command = NSMutableString(string: "ls")
        // Assigning from Swift would bridge the mutable string to an
        // immutable String before the setter runs. Key-value coding hands
        // the NSMutableString itself to the setter, so the test can see
        // whether the setter copies it.
        entry.setValue(command, forKey: "command")
        command.append(" -l")
        XCTAssertEqual(entry.command, "ls")
    }

    func testEntryKeepsItsDate() {
        let entry = CommandHistoryPopupEntry()
        let date = Date(timeIntervalSinceReferenceDate: 5)
        entry.date = date
        XCTAssertEqual(entry.date, date)
    }

    // MARK: - Loading

    func testLoadingUsesTakesEachUsesCommandAndTime() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeUse("make", time: 100)], partialCommand: "ma", sortChronologically: false)
        let rows = try rows(popup)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.command, "make")
        XCTAssertEqual(rows.first?.mainValue, "make")
        XCTAssertEqual(rows.first?.date, Date(timeIntervalSinceReferenceDate: 100))
        XCTAssertEqual(rows.first?.prefix, "")
    }

    func testLoadingHistoryEntriesTakesCommandAndTimeOfLastUse() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeEntry("git status", timeOfLastUse: 200)],
                           partialCommand: "gi",
                           sortChronologically: false)
        let rows = try rows(popup)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.command, "git status")
        XCTAssertEqual(rows.first?.mainValue, "git status")
        XCTAssertEqual(rows.first?.date, Date(timeIntervalSinceReferenceDate: 200))
        XCTAssertEqual(rows.first?.prefix, "")
    }

    func testLoadingStringsSetsThePrefixAndNoDate() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands(["ls -la"], partialCommand: "ls", sortChronologically: false)
        let rows = try rows(popup)
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.command, "ls -la")
        XCTAssertEqual(rows.first?.mainValue, "ls -la")
        XCTAssertEqual(rows.first?.prefix, "ls")
        XCTAssertNil(rows.first?.date)
    }

    func testUseWithoutTimeIsDatedAtTheReferenceDate() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeUse("ls", time: nil)], partialCommand: "l", sortChronologically: false)
        XCTAssertEqual(try rows(popup).first?.date, Date(timeIntervalSinceReferenceDate: 0))
    }

    func testSortingChronologicallyPutsTheNewestFirst() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeUse("one", time: 1), try makeUse("three", time: 3), try makeUse("two", time: 2)],
                           partialCommand: "",
                           sortChronologically: true)
        XCTAssertEqual(try rows(popup).map(\.command), ["three", "two", "one"])
    }

    func testWithoutSortingTheGivenOrderIsKept() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeUse("one", time: 1), try makeUse("three", time: 3), try makeUse("two", time: 2)],
                           partialCommand: "",
                           sortChronologically: false)
        XCTAssertEqual(try rows(popup).map(\.command), ["one", "three", "two"])
    }

    func testLoadingReplacesTheEarlierRows() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands(["a"], partialCommand: "", sortChronologically: false)
        popup.loadCommands(["b"], partialCommand: "", sortChronologically: false)
        XCTAssertEqual(try rows(popup).map(\.command), ["b"])
    }

    // MARK: - Columns

    func testDateColumnIsEmptyForARowWithoutDate() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands(["ls -la"], partialCommand: "ls", sortChronologically: false)
        let value = popup.tableView(try table(popup), objectValueFor: try column("date", of: popup), row: 0)
        XCTAssertEqual(value as? String, "")
    }

    func testDateColumnDescribesHowLongAgoTheDateWas() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeUse("make", time: 0)], partialCommand: "", sortChronologically: false)
        let value = popup.tableView(try table(popup), objectValueFor: try column("date", of: popup), row: 0)
        XCTAssertEqual(value as? String,
                       DateFormatter.dateDifferenceString(from: Date(timeIntervalSinceReferenceDate: 0)))
    }

    func testValueColumnShowsTheCommandAsAnAttributedString() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeUse("make all", time: 0)], partialCommand: "", sortChronologically: false)
        let value = popup.tableView(try table(popup), objectValueFor: try column("value", of: popup), row: 0)
        XCTAssertEqual((value as? NSAttributedString)?.string, "make all")
    }

    // MARK: - What choosing a row inserts

    func testRowWithPrefixInsertsTheWholeCommand() throws {
        let popup = try makePopup(autocomplete: true)
        attachDelegate(to: popup, typedCommand: "zzz")
        popup.loadCommands(["ls -la"], partialCommand: "ls", sortChronologically: false)
        XCTAssertEqual(insertableString(popup), "ls -la")
    }

    func testInsertsWhatFollowsTheCommandTypedWhenLoaded() throws {
        let (popup, _) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        XCTAssertEqual(insertableString(popup), "t status")
    }

    func testCommandShorterThanWhatWasTypedInsertsNothing() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeUse("ls", time: 0)], partialCommand: "lsof", sortChronologically: false)
        XCTAssertNil(insertableString(popup))
    }

    func testCommandEqualToWhatWasTypedInsertsAnEmptyString() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeUse("ls", time: 0)], partialCommand: "ls", sortChronologically: false)
        XCTAssertEqual(insertableString(popup), "")
    }

    func testNilPartialCommandInsertsTheWholeCommand() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeUse("ls -l", time: 0)], partialCommand: nil, sortChronologically: false)
        XCTAssertEqual(insertableString(popup), "ls -l")
    }

    func testAutocompleteMatchesWhatIsTypedNowIgnoringCase() throws {
        let (popup, _) = try popupWithGitStatus(autocomplete: true, typedCommand: "GIT")
        XCTAssertEqual(insertableString(popup), " status")
    }

    // “ß” matches “SS” when case is ignored, so the match in the command is
    // one UTF-16 unit shorter than what was typed.
    func testAutocompleteCutsWhereTheMatchEndsWhenCaseFoldingChangesTheLength() throws {
        let popup = try makePopup(autocomplete: true)
        attachDelegate(to: popup, typedCommand: "STRASS")
        popup.loadCommands([try makeUse("straße foo", time: 0)], partialCommand: "st", sortChronologically: false)
        XCTAssertEqual(insertableString(popup), "e foo")
    }

    func testAutocompleteInsertsNothingWhenWhatIsTypedNoLongerMatches() throws {
        let (popup, _) = try popupWithGitStatus(autocomplete: true, typedCommand: "gx")
        XCTAssertNil(insertableString(popup))
    }

    func testAutocompleteInsertsNothingWhenNothingIsTyped() throws {
        let (popup, _) = try popupWithGitStatus(autocomplete: true, typedCommand: "")
        XCTAssertNil(insertableString(popup))
    }

    func testAutocompleteWithoutDelegateUsesWhatWasTypedWhenLoaded() throws {
        let popup = try makePopup(autocomplete: true)
        popup.loadCommands([try makeUse("git status", time: 0)], partialCommand: "gi", sortChronologically: false)
        XCTAssertEqual(insertableString(popup), "t status")
    }

    func testWithoutAutocompleteWhatIsTypedNowIsIgnored() throws {
        let (popup, _) = try popupWithGitStatus(autocomplete: false, typedCommand: "zzz")
        XCTAssertEqual(insertableString(popup), "t status")
    }

    func testRowWithoutCommandInsertsNothing() throws {
        let popup = try makePopup(autocomplete: false)
        popup.loadCommands([try makeEntry(nil, timeOfLastUse: 0)], partialCommand: nil, sortChronologically: false)
        XCTAssertNil(insertableString(popup))
    }

    func testRowWithoutCommandInsertsNothingWhileTyping() throws {
        let popup = try makePopup(autocomplete: true)
        attachDelegate(to: popup, typedCommand: "x")
        popup.loadCommands([try makeEntry(nil, timeOfLastUse: 0)], partialCommand: "x", sortChronologically: false)
        XCTAssertNil(insertableString(popup))
    }

    // MARK: - Choosing a row

    func testChoosingWithoutAutocompleteInsertsTheRestAndCloses() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        makeReturnKeyDownCurrent(modifiers: [])
        popup.rowSelected(nil)
        XCTAssertEqual(delegate.insertedTexts, ["t status"])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testShiftChoosingInAutocompleteInsertsTheRest() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        makeReturnKeyDownCurrent(modifiers: [.shift])
        popup.rowSelected(nil)
        XCTAssertEqual(delegate.insertedTexts, ["t status"])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testOptionChoosingInAutocompleteInsertsTheRestAndANewline() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        makeReturnKeyDownCurrent(modifiers: [.option])
        popup.rowSelected(nil)
        XCTAssertEqual(delegate.insertedTexts, ["t status\n"])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testPlainChoosingInAutocompleteInsertsOnlyANewline() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        makeReturnKeyDownCurrent(modifiers: [])
        popup.rowSelected(nil)
        XCTAssertEqual(delegate.insertedTexts, ["\n"])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testShiftOptionChoosingInAutocompleteInsertsOnlyANewline() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        makeReturnKeyDownCurrent(modifiers: [.shift, .option])
        popup.rowSelected(nil)
        XCTAssertEqual(delegate.insertedTexts, ["\n"])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testChoosingWithNoRowSelectedInsertsANewline() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        try table(popup).deselectAll(nil)
        makeReturnKeyDownCurrent(modifiers: [])
        popup.rowSelected(nil)
        XCTAssertEqual(delegate.insertedTexts, ["\n"])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testChoosingARowThatNoLongerMatchesInsertsNothingAndCloses() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "zzz")
        makeReturnKeyDownCurrent(modifiers: [])
        popup.rowSelected(nil)
        XCTAssertEqual(delegate.insertedTexts, [])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testOptionReturnChoosesTheRow() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        makeReturnKeyDownCurrent(modifiers: [])
        popup.insertNewlineIgnoringFieldEditor(nil)
        XCTAssertEqual(delegate.insertedTexts, ["t status"])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    // MARK: - Preview

    func testPreviewShowsWhatChoosingWouldInsert() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        popup.previewCurrentRow()
        XCTAssertEqual(delegate.previews, ["t status"])
    }

    func testPreviewShowsNothingWhenChoosingWouldInsertNothing() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "zzz")
        popup.previewCurrentRow()
        XCTAssertEqual(delegate.previews, [])
    }

    // MARK: - Footer and tab

    func testOnlyTheAutocompletePopupHasAFooter() throws {
        XCTAssertEqual(footerString(try makePopup(autocomplete: true)), expectedFooter)
        XCTAssertNil(footerString(try makePopup(autocomplete: false)))
    }

    // The footer label is made while the nib loads, so the popup must know
    // that it autocompletes by then.
    func testAutocompletePopupShowsTheFooterLabel() throws {
        let autocomplete = try makePopup(autocomplete: true)
        XCTAssertTrue(labels(in: autocomplete.window?.contentView).contains(expectedFooter))
        let plain = try makePopup(autocomplete: false)
        XCTAssertFalse(labels(in: plain.window?.contentView).contains(expectedFooter))
    }

    func testTabInAutocompleteGoesToTheDelegate() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        popup.insertTab(nil)
        XCTAssertEqual(delegate.handledSelectors,
                       [RecordingPopupDelegate.HandledSelector(selector: "insertTab:",
                                                               string: "\t",
                                                               currentValue: "git status")])
    }

    func testTabWithoutAutocompleteDoesNothing() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        popup.insertTab(nil)
        XCTAssertEqual(delegate.handledSelectors, [])
        XCTAssertEqual(delegate.closeCount, 0)
    }

    func testKeyDownsAreNotForwardedByDefault() throws {
        XCTAssertFalse(try makePopup(autocomplete: false).forwardKeyDown)
        XCTAssertFalse(try makePopup(autocomplete: true).forwardKeyDown)
    }

    // MARK: - Keys that go back to the session

    func testLeftArrowInAutocompleteGoesToTheSessionAndCloses() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        makeArrowKeyDownCurrent(leftArrowKeyCode)
        popup.moveLeft(nil)
        XCTAssertEqual(delegate.keyDownCodes, [leftArrowKeyCode])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testRightArrowInAutocompleteGoesToTheSessionAndCloses() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        makeArrowKeyDownCurrent(rightArrowKeyCode)
        popup.moveRight(nil)
        XCTAssertEqual(delegate.keyDownCodes, [rightArrowKeyCode])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testLeftArrowGoesToTheSessionWhenForwardingKeyDowns() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        popup.forwardKeyDown = true
        makeArrowKeyDownCurrent(leftArrowKeyCode)
        popup.moveLeft(nil)
        XCTAssertEqual(delegate.keyDownCodes, [leftArrowKeyCode])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testRightArrowGoesToTheSessionWhenForwardingKeyDowns() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        popup.forwardKeyDown = true
        makeArrowKeyDownCurrent(rightArrowKeyCode)
        popup.moveRight(nil)
        XCTAssertEqual(delegate.keyDownCodes, [rightArrowKeyCode])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testArrowsDoNothingWithoutAutocompleteOrForwarding() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        popup.forwardKeyDown = false
        makeArrowKeyDownCurrent(leftArrowKeyCode)
        popup.moveLeft(nil)
        makeArrowKeyDownCurrent(rightArrowKeyCode)
        popup.moveRight(nil)
        XCTAssertEqual(delegate.keyDownCodes, [])
        XCTAssertEqual(delegate.closeCount, 0)
    }

    func testArrowsDoNothingWhenTheCurrentEventIsNotAKeyDown() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        makeCurrent(applicationDefinedEvent(), mask: .applicationDefined)
        popup.moveLeft(nil)
        popup.moveRight(nil)
        XCTAssertEqual(delegate.keyDownCodes, [])
        XCTAssertEqual(delegate.closeCount, 0)
    }

    func testCommandInAutocompleteSendsTheKeyDownToTheSessionAndCloses() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        makeArrowKeyDownCurrent(leftArrowKeyCode)
        popup.doCommand(by: NSSelectorFromString("cancel:"))
        XCTAssertEqual(delegate.keyDownCodes, [leftArrowKeyCode])
        XCTAssertEqual(delegate.handledSelectors, [])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    func testCommandSendsTheKeyDownToTheSessionWhenForwardingKeyDowns() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        popup.forwardKeyDown = true
        makeArrowKeyDownCurrent(leftArrowKeyCode)
        popup.doCommand(by: NSSelectorFromString("cancel:"))
        XCTAssertEqual(delegate.keyDownCodes, [leftArrowKeyCode])
        XCTAssertEqual(delegate.handledSelectors, [])
        XCTAssertEqual(delegate.closeCount, 1)
    }

    // Without autocomplete or forwarding, the popup performs the command
    // itself. Its -cancel: offers the key to the delegate first.
    func testCommandIsPerformedWithoutAutocompleteOrForwarding() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: false, typedCommand: nil)
        popup.forwardKeyDown = false
        makeArrowKeyDownCurrent(leftArrowKeyCode)
        popup.doCommand(by: NSSelectorFromString("cancel:"))
        XCTAssertEqual(delegate.keyDownCodes, [])
        XCTAssertEqual(delegate.handledSelectors.map(\.selector), ["cancel:"])
    }

    func testCommandIsPerformedWhenTheCurrentEventIsNotAKeyDown() throws {
        let (popup, delegate) = try popupWithGitStatus(autocomplete: true, typedCommand: "gi")
        makeCurrent(applicationDefinedEvent(), mask: .applicationDefined)
        popup.doCommand(by: NSSelectorFromString("cancel:"))
        XCTAssertEqual(delegate.keyDownCodes, [])
        XCTAssertEqual(delegate.handledSelectors.map(\.selector), ["cancel:"])
    }
}
