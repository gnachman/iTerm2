//
//  CommandHistoryPopupLifetimeWitnessTests.swift
//  ModernTests
//
//  Lifetime witnesses for the command history popup
//  (CommandHistoryPopupWindowController) and its rows
//  (CommandHistoryPopupEntry). Each test makes the objects inside an
//  explicit autorelease pool, keeps only weak references to them, drops the
//  last strong reference, and then checks that the weak references read nil,
//  which shows the objects were freed and not kept alive by a leak or a
//  reference cycle.
//
//  A popup is closed the way a window closes its popups when it goes away:
//  its commands are loaded, then shutdown() closes its window at once.
//  Popups are made from the real nib and never shown.
//

import AppKit
import CoreData
import XCTest
@testable import iTerm2SharedARC

final class CommandHistoryPopupLifetimeWitnessTests: XCTestCase {
    private var historyContext: NSManagedObjectContext?
    // Popups that a test keeps alive for its whole run. tearDown closes them.
    private var popups: [CommandHistoryPopupWindowController] = []

    override func tearDown() {
        for popup in popups {
            popup.shutdown()
        }
        popups = []
        historyContext = nil
        super.tearDown()
    }

    // MARK: - Helpers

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

    // History objects of both kinds the history controller returns: one use
    // of a command and one command's history entry.
    private func historyObjects() throws -> [Any] {
        let use = try XCTUnwrap(NSEntityDescription.insertNewObject(forEntityName: "CommandHistoryCommandUse",
                                                                    into: try context()) as? iTermCommandHistoryCommandUseMO)
        use.command = "git status"
        use.time = 1_000
        let entry = try XCTUnwrap(NSEntityDescription.insertNewObject(forEntityName: "CommandHistoryEntry",
                                                                      into: try context()) as? iTermCommandHistoryEntryMO)
        entry.command = "git log"
        entry.timeOfLastUse = 2_000
        return [use, entry]
    }

    // A command made fresh for each call and long enough that its copy is
    // a heap object rather than a tagged pointer, so a weak reference to the
    // copy reads nil exactly when the copy is freed.
    private func longCommand(_ suffix: String) -> NSMutableString {
        return NSMutableString(string: String(repeating: "echo lifetime witness ", count: 4) + suffix)
    }

    // Loads one command from a string and returns weak references to the
    // row made for it and to the command the row holds.
    private func loadOneRow(into popup: CommandHistoryPopupWindowController,
                            file: StaticString = #filePath,
                            line: UInt = #line) throws -> (entry: CommandHistoryPopupEntry?, command: NSString?) {
        let source = longCommand("first")
        popup.loadCommands([source], partialCommand: "", sortChronologically: false)
        let model = try XCTUnwrap(popup.unfilteredModel(), file: file, line: line)
        XCTAssertEqual(model.count, 1, file: file, line: line)
        let entry = try XCTUnwrap(model.object(at: 0) as? CommandHistoryPopupEntry, file: file, line: line)
        let command = try XCTUnwrap(entry.value(forKey: "command") as? NSString, file: file, line: line)
        XCTAssertEqual(command as String, source as String, file: file, line: line)
        // The row keeps its own copy of the command, so only the row holds it.
        XCTAssertFalse(command === source, file: file, line: line)
        return (entry, command)
    }

    // Makes a popup, loads history into it, closes it, and drops it, then
    // checks that the popup, its window and its table were all freed.
    private func checkPopupIsFreedAfterShutdown(autocomplete: Bool,
                                                file: StaticString = #filePath,
                                                line: UInt = #line) throws {
        weak var weakPopup: CommandHistoryPopupWindowController?
        weak var weakWindow: NSWindow?
        weak var weakTable: NSTableView?
        try autoreleasepool {
            let popup = try XCTUnwrap(CommandHistoryPopupWindowController(forAutoComplete: autocomplete),
                                      file: file, line: line)
            popup.loadCommands(try historyObjects(), partialCommand: "git", sortChronologically: true)
            XCTAssertEqual(popup.unfilteredModel()?.count, 2, file: file, line: line)
            weakPopup = popup
            weakWindow = popup.window
            weakTable = popup.value(forKey: "_tableView") as? NSTableView
            popup.shutdown()
        }
        // The rows copy what they need from the history objects, so nothing
        // the popup holds refers to the context.
        historyContext = nil
        XCTAssertNil(weakPopup, "popup", file: file, line: line)
        XCTAssertNil(weakWindow, "window", file: file, line: line)
        XCTAssertNil(weakTable, "table", file: file, line: line)
    }

    // MARK: - The popup

    func testAutocompletePopupIsFreedWithItsWindowAndTableAfterShutdown() throws {
        try checkPopupIsFreedAfterShutdown(autocomplete: true)
    }

    func testHistoryPopupIsFreedWithItsWindowAndTableAfterShutdown() throws {
        try checkPopupIsFreedAfterShutdown(autocomplete: false)
    }

    // The table outlives the popup here, and once the popup is freed the
    // table no longer names it as its delegate or data source.
    func testTableNoLongerPointsAtAFreedPopup() throws {
        weak var weakPopup: CommandHistoryPopupWindowController?
        var table: NSTableView?
        try autoreleasepool {
            let popup = try XCTUnwrap(CommandHistoryPopupWindowController(forAutoComplete: true))
            popup.loadCommands([longCommand("table")], partialCommand: "", sortChronologically: false)
            table = popup.value(forKey: "_tableView") as? NSTableView
            XCTAssertNotNil(table?.delegate)
            XCTAssertNotNil(table?.dataSource)
            weakPopup = popup
            popup.shutdown()
        }
        XCTAssertNil(weakPopup, "popup")
        let keptTable = try XCTUnwrap(table)
        XCTAssertNil(keptTable.delegate)
        XCTAssertNil(keptTable.dataSource)
    }

    // MARK: - Rows

    func testRowAndItsCommandAreFreedWhenTheNextLoadReplacesThem() throws {
        let popup = try XCTUnwrap(CommandHistoryPopupWindowController(forAutoComplete: false))
        popups.append(popup)
        weak var weakEntry: CommandHistoryPopupEntry?
        weak var weakCommand: NSString?
        try autoreleasepool {
            let row = try loadOneRow(into: popup)
            weakEntry = row.entry
            weakCommand = row.command
        }
        XCTAssertNotNil(weakEntry, "row while the popup still shows it")
        XCTAssertNotNil(weakCommand, "command while the popup still shows its row")
        autoreleasepool {
            popup.loadCommands([longCommand("second")], partialCommand: "", sortChronologically: false)
        }
        XCTAssertEqual(popup.unfilteredModel()?.count, 1)
        XCTAssertNil(weakEntry, "row")
        XCTAssertNil(weakCommand, "command")
    }

    func testRowAndItsCommandAreFreedWithThePopup() throws {
        weak var weakPopup: CommandHistoryPopupWindowController?
        weak var weakEntry: CommandHistoryPopupEntry?
        weak var weakCommand: NSString?
        try autoreleasepool {
            let popup = try XCTUnwrap(CommandHistoryPopupWindowController(forAutoComplete: true))
            let row = try loadOneRow(into: popup)
            weakEntry = row.entry
            weakCommand = row.command
            weakPopup = popup
            popup.shutdown()
        }
        XCTAssertNil(weakPopup, "popup")
        XCTAssertNil(weakEntry, "row")
        XCTAssertNil(weakCommand, "command")
    }
}
