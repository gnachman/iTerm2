//
//  DirectoriesPopupTests.swift
//  ModernTests
//
//  Characterization tests for DirectoriesPopupWindowController, the popup
//  that lists recent directories (Edit > Open Recent Directories), and for
//  DirectoriesPopupEntry, one row of it. The controller loads the
//  DirectoriesPopup nib, fills its model from the shell history
//  controller's directories for a host, shows each directory's last use in
//  the column whose identifier is "date", shortens long paths to fit the
//  "value" column, and inserts the chosen path through its delegate.
//
//  The controller asks iTermShellHistoryController's shared instance for
//  its data. These tests point the shared instance at a controller whose
//  database lives in a temporary directory, so the user's real history is
//  never read or written, and put the original back afterwards. No window
//  is ever ordered in.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// A shell history controller whose files live in a directory of the test's
// own, with a clock the test sets.
private final class DirectoriesPopupTestHistoryController: iTermShellHistoryController {
    static let day: TimeInterval = 24 * 60 * 60

    private let directory: String
    // The clock starts seven days and six hours before the real present, so
    // that each day a test adds to it lands a whole number of days and six
    // hours in the past. See recordPaths in the tests for why.
    var currentTime = Date.timeIntervalSinceReferenceDate - 7 * day - 6 * 60 * 60

    init?(directory: String) {
        self.directory = directory
        super.init(partially: ())
        if !finishInitialization() {
            return nil
        }
    }

    override func path(forFileNamed name: String?) -> String? {
        guard let name else {
            return directory
        }
        return (directory as NSString).appendingPathComponent(name)
    }

    override func databaseFilenamePrefix() -> String? {
        return "directories_popup_test.sqlite"
    }

    override func now() -> TimeInterval {
        return currentTime
    }
}

// A popup delegate that records the text the popup inserts and when the
// popup says it is closing. It asks the popup to close without reordering
// windows, which closes the window at once instead of scheduling work on
// the application's hotkey windows.
private final class RecordingPopupDelegate: NSObject, PopupDelegate {
    var insertedTexts = [String?]()
    var willCloseCount = 0

    func popupScreenVisibleFrame() -> NSRect { .zero }
    func popupVT100Screen() -> VT100Screen? { nil }
    func popupPresenter() -> iTermPopupWindowPresenter? { nil }
    func popupPreview(_ text: String?) {}
    func popupInsertText(_ text: String?, popup popupWindowController: iTermPopupWindowController?) {
        insertedTexts.append(text)
    }
    func popupKeyDown(_ event: NSEvent?) {}
    func popupHandle(_ selector: Selector?, string: String?, currentValue: String?) -> Bool { false }
    func popupWillClose(_ popup: iTermPopupWindowController?) {
        willCloseCount += 1
    }
    func popupWindowIsInFloatingHotkeyWindow() -> Bool { false }
    func popupIsSearching(_ searching: Bool) {}
    func popupShouldTakePrefixFromScreen() -> Bool { false }
    func popupWords(beforeInsertionPoint count: Int32) -> [String]? { [] }
    func popupWindowShouldAvoidChangingWindowOrderOnClose() -> Bool { true }
    func popupTypedCommand() -> String? { nil }
}

final class DirectoriesPopupTests: XCTestCase {
    private var directory: String?
    private var history: DirectoriesPopupTestHistoryController?
    private var sharedInstanceMethod: Method?
    private var originalSharedInstance: IMP?
    private var standInSharedInstance: IMP?
    private var controllers = [DirectoriesPopupWindowController]()

    override func setUpWithError() throws {
        try super.setUpWithError()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("DirectoriesPopupTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        directory = url.path
        let history = try XCTUnwrap(DirectoriesPopupTestHistoryController(directory: url.path))
        self.history = history

        // Make +[iTermShellHistoryController sharedInstance] return the
        // test's controller until tearDown.
        let method = try XCTUnwrap(class_getClassMethod(iTermShellHistoryController.self,
                                                        #selector(iTermShellHistoryController.sharedInstance)))
        let standIn: @convention(block) (AnyObject) -> AnyObject = { _ in history }
        let standInIMP = imp_implementationWithBlock(standIn)
        standInSharedInstance = standInIMP
        originalSharedInstance = method_setImplementation(method, standInIMP)
        sharedInstanceMethod = method
    }

    override func tearDownWithError() throws {
        for controller in controllers {
            controller.shutdown()
        }
        controllers.removeAll()
        if let method = sharedInstanceMethod, let original = originalSharedInstance {
            method_setImplementation(method, original)
        }
        // The block behind the stand-in implementation stays alive until it
        // is removed, and nothing calls it once the original is back.
        if let standInIMP = standInSharedInstance {
            imp_removeBlock(standInIMP)
        }
        sharedInstanceMethod = nil
        originalSharedInstance = nil
        standInSharedInstance = nil
        history = nil
        if let directory {
            try? FileManager.default.removeItem(atPath: directory)
        }
        directory = nil
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func makeController() -> DirectoriesPopupWindowController {
        let controller = DirectoriesPopupWindowController()
        controllers.append(controller)
        return controller
    }

    private func historyController() throws -> DirectoriesPopupTestHistoryController {
        return try XCTUnwrap(history)
    }

    // Records one use of each path at its own time, one day apart, so that
    // each directory has a different last use and the latest is used most
    // recently and so sorts first. The popup shows each last use relative to
    // the real present, in English as a count of days rounded to the
    // nearest and in other languages through NSRelativeDateTimeFormatter.
    // Because the uses fall between one and seven days ago and six hours past
    // a whole day, every one of those counts a different number of days for
    // each use, however long the test takes and whatever the language, and
    // an hour's shift from daylight saving time changes none of them. A test
    // can record at most six paths this way.
    @discardableResult
    private func recordPaths(_ paths: [String]) throws -> [iTermRecentDirectoryMO] {
        let history = try historyController()
        var result = [iTermRecentDirectoryMO]()
        for path in paths {
            history.currentTime += DirectoriesPopupTestHistoryController.day
            result.append(try XCTUnwrap(history.recordUse(ofPath: path, onHost: nil, isChange: true)))
        }
        return result
    }

    private func tableView(of controller: DirectoriesPopupWindowController) throws -> NSTableView {
        return try XCTUnwrap(controller.value(forKey: "_tableView") as? NSTableView)
    }

    private func mainColumn(of controller: DirectoriesPopupWindowController) throws -> NSTableColumn {
        return try XCTUnwrap(controller.value(forKey: "_mainColumn") as? NSTableColumn)
    }

    private func column(_ identifier: String, of controller: DirectoriesPopupWindowController) throws -> NSTableColumn {
        let table = try tableView(of: controller)
        return try XCTUnwrap(table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier(identifier)))
    }

    private func entries(of model: PopupModel?) -> [DirectoriesPopupEntry] {
        guard let model else {
            return []
        }
        return (0..<model.count).compactMap { model.object(at: $0) as? DirectoriesPopupEntry }
    }

    private func expectedDateString(_ directory: iTermRecentDirectoryMO) -> String? {
        let lastUse = directory.lastUse?.doubleValue ?? 0
        return DateFormatter.dateDifferenceString(from: Date(timeIntervalSinceReferenceDate: lastUse))
    }

    // MARK: - Runtime names

    func testClassesAreFoundByTheirRuntimeNamesWithTheirSuperclasses() throws {
        let controllerClass: AnyClass = try XCTUnwrap(NSClassFromString("DirectoriesPopupWindowController"))
        XCTAssertTrue(class_getSuperclass(controllerClass) === iTermPopupWindowController.self)
        let entryClass: AnyClass = try XCTUnwrap(NSClassFromString("DirectoriesPopupEntry"))
        XCTAssertTrue(class_getSuperclass(entryClass) === PopupEntry.self)
    }

    // MARK: - DirectoriesPopupEntry

    func testEntryStartsWithNoDirectoryAndKeepsTheOneItIsGiven() throws {
        let directory = try XCTUnwrap(recordPaths(["/entry/path"]).first)
        let entry = DirectoriesPopupEntry()
        XCTAssertNil(entry.entry)
        XCTAssertEqual(entry.mainValue, "")
        entry.entry = directory
        XCTAssertTrue(entry.entry === directory)
        XCTAssertTrue(entry.value(forKey: "entry") as AnyObject === directory)
        entry.entry = nil
        XCTAssertNil(entry.entry)
    }

    // MARK: - init

    func testInitLoadsTheNibAndHandsItsTableToThePopup() throws {
        let controller = makeController()
        let window = try XCTUnwrap(controller.window)
        XCTAssertEqual(NSStringFromClass(type(of: window)), "PopupWindow")
        XCTAssertFalse(window.isVisible)
        let table = try tableView(of: controller)
        XCTAssertTrue(table.window === window)
        XCTAssertTrue(table.delegate === controller)
        XCTAssertTrue(table.dataSource === controller)
        XCTAssertTrue(window.delegate === controller)
        XCTAssertEqual(try mainColumn(of: controller).identifier.rawValue, "value")
        // The superclass keeps the table it was given in its tableView_
        // instance variable.
        XCTAssertTrue(controller.value(forKey: "tableView_") as AnyObject === table)
        XCTAssertEqual(controller.unfilteredModel()?.count, 0)
    }

    // The popup is shown before its data is loaded, so init itself must load
    // the nib and give the superclass the table; a nib loaded later would
    // leave the superclass with no table to reload.
    func testInitLoadsTheNibBeforeReturningAndGivesTheSuperclassItsTable() throws {
        let controller = makeController()

        // Checked before anything reads the window, which would load the nib.
        XCTAssertTrue(controller.isWindowLoaded)
        let outlet = try XCTUnwrap(controller.value(forKey: "_tableView") as? NSTableView)
        XCTAssertTrue(controller.value(forKey: "tableView_") as AnyObject === outlet)
    }

    // PseudoTerminal opens the popup, which sets its delegate, and then loads
    // the directories. The table then has one row per directory, the first
    // row is selected, and the table's data source (the controller, as the
    // nib connects it) gives each row's date.
    func testLoadingAPopupThatHasADelegateShowsTheRowsAndSelectsTheFirst() throws {
        let directories = try recordPaths(["/first", "/second"])
        let controller = makeController()
        let delegate = RecordingPopupDelegate()
        controller.delegate = delegate

        controller.loadDirectories(forHost: nil)

        let table = try tableView(of: controller)
        XCTAssertEqual(table.numberOfRows, 2)
        XCTAssertEqual(table.selectedRow, 0)
        let dataSource = try XCTUnwrap(table.dataSource)
        let row0 = dataSource.tableView?(table, objectValueFor: try column("date", of: controller), row: 0) as? String
        XCTAssertEqual(row0, expectedDateString(directories[1]))
    }

    // MARK: - loadDirectoriesForHost:

    func testLoadFillsTheModelWithOneEntryPerDirectoryInScoreOrder() throws {
        let directories = try recordPaths(["/first", "/second", "/third"])
        let controller = makeController()

        controller.loadDirectories(forHost: nil)

        // The most recently used directory sorts first.
        let expected = Array(directories.reversed())
        let unfiltered = entries(of: controller.unfilteredModel())
        XCTAssertEqual(unfiltered.count, 3)
        for (entry, directory) in zip(unfiltered, expected) {
            XCTAssertTrue(entry.entry === directory)
            XCTAssertEqual(entry.mainValue, directory.path)
        }
        // reloadData: copied every entry into the filtered model, and the
        // table shows them.
        XCTAssertEqual(entries(of: controller.model()).map { $0.mainValue }, ["/third", "/second", "/first"])
        XCTAssertEqual(try tableView(of: controller).numberOfRows, 3)
    }

    func testLoadingAgainReplacesTheEntries() throws {
        try recordPaths(["/first", "/second"])
        let controller = makeController()
        controller.loadDirectories(forHost: nil)
        try recordPaths(["/third"])

        controller.loadDirectories(forHost: nil)

        XCTAssertEqual(entries(of: controller.unfilteredModel()).map { $0.mainValue },
                       ["/third", "/second", "/first"])
        XCTAssertEqual(controller.model()?.count, 3)
    }

    func testLoadingForAHostWithNoDirectoriesEmptiesTheModel() throws {
        try recordPaths(["/first"])
        let controller = makeController()
        controller.loadDirectories(forHost: nil)
        XCTAssertEqual(controller.unfilteredModel()?.count, 1)

        controller.loadDirectories(forHost: VT100RemoteHost(username: "nobody", hostname: "nowhere.example"))

        XCTAssertEqual(controller.unfilteredModel()?.count, 0)
        XCTAssertEqual(controller.model()?.count, 0)
    }

    // MARK: - tableView:objectValueForTableColumn:row:

    func testDateColumnShowsWhenTheRowsDirectoryWasLastUsed() throws {
        let directories = try recordPaths(["/first", "/second"])
        let controller = makeController()
        controller.loadDirectories(forHost: nil)
        let table = try tableView(of: controller)
        let dateColumn = try column("date", of: controller)

        // Row 0 is the most recently used directory.
        let row0 = controller.tableView(table, objectValueFor: dateColumn, row: 0) as? String
        let row1 = controller.tableView(table, objectValueFor: dateColumn, row: 1) as? String
        XCTAssertEqual(row0, expectedDateString(directories[1]))
        XCTAssertEqual(row1, expectedDateString(directories[0]))
        XCTAssertNotNil(row0)
        XCTAssertNotEqual(row0, row1)
    }

    func testDateColumnCountsRowsFromTheBottomWhenThePopupIsAboveTheCursor() throws {
        let directories = try recordPaths(["/first", "/second"])
        let controller = makeController()
        controller.loadDirectories(forHost: nil)
        let table = try tableView(of: controller)
        let dateColumn = try column("date", of: controller)

        controller.setOnTop(true)

        // Above the cursor the list is upside down, so row 0 is the last
        // entry of the model: the least recently used directory.
        let row0 = controller.tableView(table, objectValueFor: dateColumn, row: 0) as? String
        XCTAssertEqual(row0, expectedDateString(directories[0]))
    }

    func testValueColumnShowsThePathAsAnAttributedString() throws {
        try recordPaths(["/value/column"])
        let controller = makeController()
        controller.loadDirectories(forHost: nil)
        let table = try tableView(of: controller)

        let value = controller.tableView(table, objectValueFor: try mainColumn(of: controller), row: 0)

        let attributed = try XCTUnwrap(value as? NSAttributedString)
        XCTAssertEqual(attributed.string, "/value/column")
    }

    // A row whose entry has no directory has no last use, which reads as 0:
    // the reference date, 1 January 2001.
    func testDateColumnForAnEntryWithNoDirectoryShowsTheReferenceDate() throws {
        let controller = makeController()
        controller.unfilteredModel()?.add(DirectoriesPopupEntry())
        controller.reloadData(true)
        let table = try tableView(of: controller)

        let row0 = controller.tableView(table, objectValueFor: try column("date", of: controller), row: 0) as? String

        XCTAssertEqual(row0, DateFormatter.dateDifferenceString(from: Date(timeIntervalSinceReferenceDate: 0)))
    }

    // MARK: - rowSelected:

    func testChoosingARowInsertsItsPathAndClosesThePopup() throws {
        try recordPaths(["/first", "/second"])
        let controller = makeController()
        let delegate = RecordingPopupDelegate()
        controller.delegate = delegate
        controller.loadDirectories(forHost: nil)
        let table = try tableView(of: controller)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertEqual(table.selectedRow, 1)

        controller.rowSelected(nil)

        XCTAssertEqual(delegate.insertedTexts, ["/first"])
        // The superclass's rowSelected: closed the popup, which told the
        // delegate and then forgot it.
        XCTAssertEqual(delegate.willCloseCount, 1)
        XCTAssertNil(controller.delegate)
    }

    func testChoosingARowAboveTheCursorCountsRowsFromTheBottom() throws {
        try recordPaths(["/first", "/second"])
        let controller = makeController()
        let delegate = RecordingPopupDelegate()
        controller.delegate = delegate
        controller.loadDirectories(forHost: nil)
        controller.setOnTop(true)
        let table = try tableView(of: controller)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)

        controller.rowSelected(nil)

        XCTAssertEqual(delegate.insertedTexts, ["/second"])
    }

    func testChoosingWithNoRowSelectedDoesNothing() throws {
        try recordPaths(["/first"])
        let controller = makeController()
        let delegate = RecordingPopupDelegate()
        controller.delegate = delegate
        controller.loadDirectories(forHost: nil)
        let table = try tableView(of: controller)
        table.deselectAll(nil)
        XCTAssertEqual(table.selectedRow, -1)

        controller.rowSelected(nil)

        XCTAssertEqual(delegate.insertedTexts, [])
        XCTAssertEqual(delegate.willCloseCount, 0)
        XCTAssertTrue(controller.delegate === delegate)
    }

    func testChoosingAnEntryWithNoDirectoryInsertsNil() throws {
        let controller = makeController()
        let delegate = RecordingPopupDelegate()
        controller.delegate = delegate
        controller.unfilteredModel()?.add(DirectoriesPopupEntry())
        controller.reloadData(true)
        let table = try tableView(of: controller)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        XCTAssertEqual(table.selectedRow, 0)

        controller.rowSelected(nil)

        XCTAssertEqual(delegate.insertedTexts, [nil])
        XCTAssertEqual(delegate.willCloseCount, 1)
    }

    // MARK: - shrunkToFitAttributedString:inEntry:baseAttributes:

    func testShrinkingAbbreviatesTheComponentsTheHistorySaysAreSafeToFitTheValueColumn() throws {
        let paths = ["/alpha1/bravo1/charlie1/delta1/echo1/foxtrot1",
                     "/alpha1/bravo1/charlie2/delta1/echo1/foxtrot1",
                     "/alpha1/bravo1/charlie1/delta1/echo2"]
        let directories = try recordPaths(paths)
        let controller = makeController()
        let mainColumn = try mainColumn(of: controller)
        mainColumn.width = 80
        let entry = DirectoriesPopupEntry()
        entry.entry = directories[0]
        let font = NSFont.systemFont(ofSize: 13)
        let baseAttributes: [NSAttributedString.Key: Any] = [.font: font]
        let input = NSAttributedString(string: paths[0], attributes: baseAttributes)

        let shrunk = controller.shrunk(toFit: input, in: entry, baseAttributes: baseAttributes)

        let safeIndexes = try historyController().abbreviationSafeIndexes(inRecentDirectory: directories[0])
        let expected = directories[0].attributedString(for: mainColumn,
                                                       basedOn: input,
                                                       baseAttributes: baseAttributes,
                                                       abbreviationSafeComponents: safeIndexes)
        XCTAssertEqual(shrunk?.string, expected?.string)
        // Only the components that tell no two directories apart were
        // shortened: charlie1 and echo1 stay whole.
        XCTAssertEqual(shrunk?.string, "/a/b/charlie1/d/echo1/foxtrot1")
    }

    func testShrinkingAnEntryWithNoDirectoryGivesNil() throws {
        let controller = makeController()
        let input = NSAttributedString(string: "/some/path")

        let shrunk = controller.shrunk(toFit: input, in: DirectoriesPopupEntry(), baseAttributes: [:])

        XCTAssertNil(shrunk)
    }

    // MARK: - truncatedMainValueForEntry:

    func testTruncatedMainValueIsTheWholePathEvenWhenLong() throws {
        let longPath = "/" + String(repeating: "x", count: 300)
        let directory = try XCTUnwrap(recordPaths([longPath]).first)
        let controller = makeController()
        let entry = DirectoriesPopupEntry()
        entry.entry = directory
        entry.mainValue = "something else"

        XCTAssertEqual(controller.truncatedMainValue(for: entry), longPath)
        XCTAssertNil(controller.truncatedMainValue(for: DirectoriesPopupEntry()))
    }

    // MARK: - shouldEscapeShellCharacters

    func testPathsAreEscapedForTheShell() throws {
        XCTAssertTrue(makeController().shouldEscapeShellCharacters())
    }
}
