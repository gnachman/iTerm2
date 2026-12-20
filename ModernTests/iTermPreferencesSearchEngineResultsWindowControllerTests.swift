//
//  iTermPreferencesSearchEngineResultsWindowControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermPreferencesSearchEngineResultsWindowController,
//  the File's Owner of iTermPreferencesSearchEngineResultsWindowController.xib.
//  The classic Settings window shows this controller's panel under its search
//  field: a table with one row per matching settings document, which the
//  search field's arrow keys and Return key move through and choose from.
//  Selecting a row tells the delegate which document is selected, and
//  activating a row (a click or Return) tells the delegate which document
//  was chosen.
//
//  The outlets are read by their key-value coding names, as the xib connects
//  them, and the table's action is sent by selector, as the table sends it,
//  so the same tests run against an implementation in either language. The
//  panel is loaded from its nib but never put on screen.
//

import AppKit
import ObjectiveC
import XCTest
@testable import iTerm2SharedARC

// Records every call the results panel makes to its delegate.
private final class SERPDelegateRecorder: NSObject, iTermPreferencesSearchEngineResultsWindowControllerDelegate {
    // Each selection change, in order. A nil entry means that no row was selected.
    var selected: [iTermPreferencesSearchDocument?] = []
    var activated: [iTermPreferencesSearchDocument] = []

    @objc(preferencesSearchEngineResultsDidSelectDocument:)
    func preferencesSearchEngineResultsDidSelect(_ document: iTermPreferencesSearchDocument?) {
        selected.append(document)
    }

    @objc(preferencesSearchEngineResultsDidActivateDocument:)
    func preferencesSearchEngineResultsDidActivate(_ document: iTermPreferencesSearchDocument) {
        activated.append(document)
    }
}

final class iTermPreferencesSearchEngineResultsWindowControllerTests: XCTestCase {
    private static let nibName = "iTermPreferencesSearchEngineResultsWindowController"

    // MARK: - Helpers

    // Makes the controller as PreferencePanel does, by naming the nib.
    private func newController() -> iTermPreferencesSearchEngineResultsWindowController {
        return iTermPreferencesSearchEngineResultsWindowController(windowNibName: Self.nibName)
    }

    // A controller whose window has been loaded from the nib, so that its
    // outlets are connected.
    private func loadedController() throws -> iTermPreferencesSearchEngineResultsWindowController {
        let controller = newController()
        _ = try XCTUnwrap(controller.window)
        return controller
    }

    private func tableView(of controller: NSObject) throws -> NSTableView {
        return try XCTUnwrap(controller.value(forKey: "_tableView") as? NSTableView)
    }

    private func documents(_ count: Int) -> [iTermPreferencesSearchDocument] {
        return (0..<count).map { index in
            iTermPreferencesSearchDocument(displayName: "Setting number \(index)",
                                           identifier: "SERPTest\(index)",
                                           keywordPhrases: [],
                                           profileTypes: .all)
        }
    }

    private func select(_ row: Int, in tableView: NSTableView) {
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    // The window height the panel takes for the given number of visible rows:
    // the panel's frame around a scroll view whose content holds that many rows.
    private func expectedWindowHeight(rows: Int,
                                      controller: iTermPreferencesSearchEngineResultsWindowController) throws -> CGFloat {
        let window = try XCTUnwrap(controller.window)
        let table = try tableView(of: controller)
        let scrollView = try XCTUnwrap(table.enclosingScrollView)
        let tableHeight = (table.rowHeight + table.intercellSpacing.height) * CGFloat(rows)
        let scrollerClass: AnyClass? = scrollView.verticalScroller.map { type(of: $0) }
        let contentHeight = NSScrollView.frameSize(forContentSize: NSSize(width: 100, height: tableHeight),
                                                   horizontalScrollerClass: nil,
                                                   verticalScrollerClass: scrollerClass,
                                                   borderType: scrollView.borderType,
                                                   controlSize: .regular,
                                                   scrollerStyle: scrollView.scrollerStyle).height
        return NSPanel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 100, height: contentHeight),
                                 styleMask: window.styleMask).height
    }

    // MARK: - Nib loading

    // Loads the nib as PreferencePanel does and checks that the File's Owner
    // is of the class, that both outlets are connected to views in the panel,
    // and that the table's data source, delegate and action, and the
    // window's delegate, all go to the controller.
    func testNibLoadsWithEveryOutletAndAction() throws {
        let controller = newController()
        let window = try XCTUnwrap(controller.window)
        let controllerClass: AnyClass = try XCTUnwrap(object_getClass(controller))
        XCTAssertEqual(NSStringFromClass(controllerClass), "iTermPreferencesSearchEngineResultsWindowController")
        XCTAssertTrue(window is NSPanel)
        XCTAssertTrue(window.delegate === controller)

        let table = try tableView(of: controller)
        let effectView = try XCTUnwrap(controller.value(forKey: "_visualEffectView") as? NSVisualEffectView)
        XCTAssertTrue(table.window === window)
        XCTAssertTrue(effectView.window === window)
        XCTAssertTrue(table.isDescendant(of: effectView))

        XCTAssertTrue(table.dataSource === controller)
        XCTAssertTrue(table.delegate === controller)
        XCTAssertTrue(table.target === controller)
        XCTAssertEqual(table.action, NSSelectorFromString("action:"))
        XCTAssertTrue(controller.responds(to: NSSelectorFromString("action:")))
    }

    // Loading the window makes it transparent with a content background
    // material, and, with no documents yet, invisible.
    func testWindowDidLoadMakesAnInvisibleClearPanel() throws {
        let controller = try loadedController()
        let window = try XCTUnwrap(controller.window)
        let effectView = try XCTUnwrap(controller.value(forKey: "_visualEffectView") as? NSVisualEffectView)
        XCTAssertEqual(effectView.material, .contentBackground)
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.backgroundColor, NSColor.clear)
        XCTAssertEqual(window.alphaValue, 0)
    }

    // MARK: - Documents

    // Assigning documents fills the table, one row per document, and the
    // controller keeps its own copy of the array it was given.
    func testSettingDocumentsReloadsTheTableAndKeepsACopy() throws {
        let controller = try loadedController()
        let table = try tableView(of: controller)
        let docs = documents(3)
        let mutable = NSMutableArray(array: docs)
        controller.setValue(mutable, forKey: "documents")
        mutable.removeAllObjects()

        XCTAssertEqual(controller.documents.count, 3)
        XCTAssertTrue(controller.documents.elementsEqual(docs, by: ===))
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(table.dataSource?.numberOfRows?(in: table), 3)
    }

    // The table asks its data source for the number of rows, which is the
    // number of documents.
    func testNumberOfRowsIsTheNumberOfDocuments() throws {
        let controller = try loadedController()
        let table = try tableView(of: controller)
        let dataSource = try XCTUnwrap(table.dataSource)
        XCTAssertEqual(dataSource.numberOfRows?(in: table), 0)
        controller.documents = documents(4)
        XCTAssertEqual(dataSource.numberOfRows?(in: table), 4)
        controller.documents = []
        XCTAssertEqual(dataSource.numberOfRows?(in: table), 0)
    }

    // Each row is a text field showing its document's display name,
    // truncated at the end, under the identifier “Search Result”.
    func testViewForRowShowsTheDisplayName() throws {
        let controller = try loadedController()
        let table = try tableView(of: controller)
        let docs = documents(3)
        controller.documents = docs
        let delegate = try XCTUnwrap(table.delegate)
        let view = try XCTUnwrap(delegate.tableView?(table, viewFor: table.tableColumns.first, row: 1))
        let field = try XCTUnwrap(view as? NSTextField)
        XCTAssertEqual(field.stringValue, docs[1].displayName)
        XCTAssertEqual(field.identifier?.rawValue, "Search Result")
        XCTAssertEqual(field.lineBreakMode, .byTruncatingTail)
    }

    // MARK: - Frame and visibility

    // With documents the panel becomes visible and takes the height of one
    // row per document, keeping its top edge where it was.
    func testDocumentsSizeThePanelAndShowIt() throws {
        let controller = try loadedController()
        let window = try XCTUnwrap(controller.window)
        let top = window.frame.maxY
        controller.documents = documents(3)
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertEqual(window.frame.height, try expectedWindowHeight(rows: 3, controller: controller))
        XCTAssertEqual(window.frame.maxY, top)

        controller.documents = documents(5)
        XCTAssertEqual(window.frame.height, try expectedWindowHeight(rows: 5, controller: controller))
        XCTAssertEqual(window.frame.maxY, top)
    }

    // The panel shows at most twenty rows; more documents scroll.
    func testThePanelShowsAtMostTwentyRows() throws {
        let controller = try loadedController()
        let window = try XCTUnwrap(controller.window)
        controller.documents = documents(25)
        XCTAssertEqual(window.frame.height, try expectedWindowHeight(rows: 20, controller: controller))
        XCTAssertEqual(try tableView(of: controller).numberOfRows, 25)
    }

    // Assigning more documents when the panel already shows its most rows
    // leaves the frame alone, and the table still gets every new row.
    func testMoreDocumentsAtTheMostRowsReloadTheTable() throws {
        let controller = try loadedController()
        let window = try XCTUnwrap(controller.window)
        let table = try tableView(of: controller)
        controller.documents = documents(25)
        XCTAssertEqual(table.numberOfRows, 25)
        let frame = window.frame
        controller.documents = documents(30)
        XCTAssertEqual(window.frame, frame)
        XCTAssertEqual(table.numberOfRows, 30)
    }

    // Assigning no documents hides the panel and leaves its frame alone.
    func testNoDocumentsHideThePanelWithoutResizingIt() throws {
        let controller = try loadedController()
        let window = try XCTUnwrap(controller.window)
        controller.documents = documents(2)
        let frame = window.frame
        XCTAssertEqual(window.alphaValue, 1)
        controller.documents = []
        XCTAssertEqual(window.alphaValue, 0)
        XCTAssertEqual(window.frame, frame)
    }

    // Assigning documents before the window is loaded loads it, and the
    // panel is sized and shown all the same.
    func testDocumentsBeforeTheWindowLoadsSizeAndShowThePanel() throws {
        let controller = newController()
        XCTAssertFalse(controller.isWindowLoaded)
        controller.documents = documents(2)
        XCTAssertTrue(controller.isWindowLoaded)
        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(window.alphaValue, 1)
        XCTAssertEqual(window.frame.height, try expectedWindowHeight(rows: 2, controller: controller))
        XCTAssertEqual(try tableView(of: controller).numberOfRows, 2)
    }

    // MARK: - Selection

    // The selected document is the one in the selected row, or nil when no
    // row is selected.
    func testSelectedDocumentFollowsTheTableSelection() throws {
        let controller = try loadedController()
        let table = try tableView(of: controller)
        let docs = documents(3)
        controller.documents = docs
        XCTAssertNil(controller.selectedDocument)
        select(2, in: table)
        XCTAssertTrue(controller.selectedDocument === docs[2])
        select(0, in: table)
        XCTAssertTrue(controller.selectedDocument === docs[0])
        table.deselectAll(nil)
        XCTAssertNil(controller.selectedDocument)
    }

    // Each change of the table's selection tells the delegate the newly
    // selected document, or nil when the selection was cleared.
    func testSelectionChangesTellTheDelegate() throws {
        let controller = try loadedController()
        let table = try tableView(of: controller)
        let recorder = SERPDelegateRecorder()
        controller.delegate = recorder
        let docs = documents(3)
        controller.documents = docs
        select(1, in: table)
        table.deselectAll(nil)
        XCTAssertEqual(recorder.selected.count, 2)
        XCTAssertTrue(recorder.selected.first.flatMap { $0 } === docs[1])
        XCTAssertNil(recorder.selected.last.flatMap { $0 })
        XCTAssertTrue(recorder.activated.isEmpty)
    }

    // Before the window loads there is no table and no selection, and moving
    // the selection neither loads the window nor tells the delegate anything.
    func testNothingIsSelectedBeforeTheWindowLoads() throws {
        let controller = newController()
        let recorder = SERPDelegateRecorder()
        controller.delegate = recorder
        XCTAssertNil(controller.selectedDocument)
        controller.moveDown(nil)
        controller.moveUp(nil)
        XCTAssertNil(controller.selectedDocument)
        XCTAssertFalse(controller.isWindowLoaded)
        XCTAssertTrue(recorder.selected.isEmpty)
        XCTAssertTrue(recorder.activated.isEmpty)
    }

    // MARK: - Activation

    // The table's action activates the selected document, and does nothing
    // when no row is selected.
    func testActionActivatesTheSelectedDocument() throws {
        let controller = try loadedController()
        let table = try tableView(of: controller)
        let recorder = SERPDelegateRecorder()
        controller.delegate = recorder
        let docs = documents(3)
        controller.documents = docs
        _ = controller.perform(NSSelectorFromString("action:"), with: nil)
        XCTAssertTrue(recorder.activated.isEmpty)
        select(2, in: table)
        _ = controller.perform(NSSelectorFromString("action:"), with: table)
        XCTAssertEqual(recorder.activated.count, 1)
        XCTAssertTrue(recorder.activated.first === docs[2])
    }

    // Return in the search field activates the selected document, as the
    // table's action does.
    func testInsertNewlineActivatesTheSelectedDocument() throws {
        let controller = try loadedController()
        let table = try tableView(of: controller)
        let recorder = SERPDelegateRecorder()
        controller.delegate = recorder
        let docs = documents(3)
        controller.documents = docs
        controller.insertNewline(nil)
        XCTAssertTrue(recorder.activated.isEmpty)
        select(1, in: table)
        controller.insertNewline(nil)
        XCTAssertEqual(recorder.activated.count, 1)
        XCTAssertTrue(recorder.activated.first === docs[1])
    }

    // MARK: - Moving the selection

    // Down arrow selects the next row, starting from the first when nothing
    // is selected, and stays on the last row.
    func testMoveDownSelectsTheNextRowAndStopsAtTheLast() throws {
        let controller = try loadedController()
        let table = try tableView(of: controller)
        controller.documents = documents(3)
        XCTAssertEqual(table.selectedRow, -1)
        controller.moveDown(nil)
        XCTAssertEqual(table.selectedRow, 0)
        controller.moveDown(nil)
        XCTAssertEqual(table.selectedRow, 1)
        controller.moveDown(nil)
        XCTAssertEqual(table.selectedRow, 2)
        controller.moveDown(nil)
        XCTAssertEqual(table.selectedRow, 2)
    }

    // Up arrow selects the previous row, stays on the first row, and does
    // nothing when no row is selected.
    func testMoveUpSelectsThePreviousRowAndStopsAtTheFirst() throws {
        let controller = try loadedController()
        let table = try tableView(of: controller)
        controller.documents = documents(3)
        controller.moveUp(nil)
        XCTAssertEqual(table.selectedRow, -1)
        select(2, in: table)
        controller.moveUp(nil)
        XCTAssertEqual(table.selectedRow, 1)
        controller.moveUp(nil)
        XCTAssertEqual(table.selectedRow, 0)
        controller.moveUp(nil)
        XCTAssertEqual(table.selectedRow, 0)
    }
}
