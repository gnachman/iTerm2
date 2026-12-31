//
//  iTermRegisteredFunctionsTableViewDelegateTests.swift
//  ModernTests
//
//  Characterization tests for iTermRegisteredFunctionsTableViewDelegate, the
//  data source and delegate of the Script Console inspector's table of
//  functions that Python scripts have registered, and for
//  iTermRegisteredFunctionProxy, the private class that holds one row of that
//  table. iTermScriptInspector.xib creates the delegate by its class name and
//  connects it to the table, and the delegate builds each cell's reuse
//  identifier from the proxy's class name, so both classes are reached here
//  by their Objective-C names as well as through their methods.
//
//  The rows come from -[iTermAPIHelper serverOriginatedRPCSubscriptions] and
//  the script names from -[iTermAPIHelper scriptHistoryEntryForConnectionKey:].
//  The tests give the shared helper a subscription dictionary and an API
//  server stand-in of their own, through key-value coding of its instance
//  variables, and put both back afterward. No window is created or shown.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermRegisteredFunctionsTableViewDelegateTests: XCTestCase {
    private let delegateClassName = "iTermRegisteredFunctionsTableViewDelegate"
    private let proxyClassName = "iTermRegisteredFunctionProxy"
    private let subscriptionsKey = "_internalServerOriginatedRPCSubscriptions"
    private let apiServerKey = "_apiServer"

    private var savedSubscriptions: Any?
    private var savedAPIServer: Any?
    private var addedHistoryEntries: [iTermScriptHistoryEntry] = []

    // Stands in for the helper's iTermAPIServer, which maps a connection key
    // to the key of the script history entry for that connection.
    private final class FakeAPIServer: NSObject {
        var websocketKeys: [String: String] = [:]
        var requestedConnectionKeys: [String?] = []

        @objc(websocketKeyForConnectionKey:)
        func websocketKey(forConnectionKey connectionKey: String?) -> String? {
            requestedConnectionKeys.append(connectionKey)
            guard let connectionKey else {
                return nil
            }
            return websocketKeys[connectionKey]
        }
    }

    // A table view that records the views asked of it and the reloads, and
    // hands back a view chosen by the test.
    private final class RecordingTableView: NSTableView {
        var requestedIdentifiers: [String] = []
        var requestedOwners: [AnyObject?] = []
        var viewToMake: NSView?
        var reloadCount = 0

        override func makeView(withIdentifier identifier: NSUserInterfaceItemIdentifier,
                               owner: Any?) -> NSView? {
            requestedIdentifiers.append(identifier.rawValue)
            requestedOwners.append(owner as AnyObject?)
            return viewToMake
        }

        override func reloadData() {
            reloadCount += 1
            super.reloadData()
        }
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        let helper = try XCTUnwrap(iTermAPIHelper.sharedInstance())
        savedSubscriptions = helper.value(forKey: subscriptionsKey)
        savedAPIServer = helper.value(forKey: apiServerKey)
        helper.setValue(NSMutableDictionary(), forKey: subscriptionsKey)
        helper.setValue(FakeAPIServer(), forKey: apiServerKey)
    }

    override func tearDownWithError() throws {
        let helper = try XCTUnwrap(iTermAPIHelper.sharedInstance())
        helper.setValue(savedSubscriptions, forKey: subscriptionsKey)
        helper.setValue(savedAPIServer, forKey: apiServerKey)
        for entry in addedHistoryEntries {
            iTermScriptHistory.sharedInstance().removeEntry(entry)
        }
        addedHistoryEntries = []
        try super.tearDownWithError()
    }

    // MARK: - Helpers

    private func subscriptions() throws -> NSMutableDictionary {
        let helper = try XCTUnwrap(iTermAPIHelper.sharedInstance())
        return try XCTUnwrap(helper.value(forKey: subscriptionsKey) as? NSMutableDictionary)
    }

    private func fakeServer() throws -> FakeAPIServer {
        let helper = try XCTUnwrap(iTermAPIHelper.sharedInstance())
        return try XCTUnwrap(helper.value(forKey: apiServerKey) as? FakeAPIServer)
    }

    // Registers a function the way the helper records one: the signature maps
    // to a tuple of the connection key and the notification request. A nil
    // role leaves the request out of the tuple.
    private func addSubscription(_ signature: String,
                                 connectionKey: String? = nil,
                                 role: ITMRPCRegistrationRequest_Role? = .generic) throws {
        var request: ITMNotificationRequest?
        if let role {
            let notificationRequest = ITMNotificationRequest()
            let registration: ITMRPCRegistrationRequest? = notificationRequest.rpcRegistrationRequest
            registration?.role = role
            request = notificationRequest
        }
        let tuple = iTermTuple<NSString, ITMNotificationRequest>(object: connectionKey as NSString?,
                                                                 andObject: request)
        try subscriptions().setObject(tuple, forKey: signature as NSString)
    }

    private func addHistoryEntry(name: String, websocketKey: String, connectionKey: String) throws {
        let entry = iTermScriptHistoryEntry(name: name,
                                            fullPath: nil,
                                            identifier: websocketKey,
                                            relaunch: nil)
        iTermScriptHistory.sharedInstance().addEntry(entry)
        addedHistoryEntries.append(entry)
        try fakeServer().websocketKeys[connectionKey] = websocketKey
    }

    private func makeDelegate() -> iTermRegisteredFunctionsTableViewDelegate {
        return iTermRegisteredFunctionsTableViewDelegate()
    }

    private func rowCount(_ delegate: iTermRegisteredFunctionsTableViewDelegate,
                          tableView: NSTableView = NSTableView()) throws -> Int {
        let dataSource: NSTableViewDataSource = delegate
        return try XCTUnwrap(dataSource.numberOfRows?(in: tableView))
    }

    private func cell(_ delegate: iTermRegisteredFunctionsTableViewDelegate,
                      column: String,
                      row: Int,
                      tableView: NSTableView = NSTableView()) throws -> NSTableCellView {
        let tableDelegate: NSTableViewDelegate = delegate
        let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(column))
        let view = try XCTUnwrap(tableDelegate.tableView?(tableView, viewFor: tableColumn, row: row))
        return try XCTUnwrap(view as? NSTableCellView)
    }

    private func text(_ delegate: iTermRegisteredFunctionsTableViewDelegate,
                      column: String,
                      row: Int) throws -> String {
        let textField = try XCTUnwrap(cell(delegate, column: column, row: row).textField)
        return textField.stringValue
    }

    // The text of each column of every row, in row order.
    private func table(_ delegate: iTermRegisteredFunctionsTableViewDelegate) throws -> [[String]] {
        return try (0..<rowCount(delegate)).map { row in
            try ["signature", "role", "script"].map { column in
                try text(delegate, column: column, row: row)
            }
        }
    }

    // Each row's signature paired with the text of one other column, sorted
    // by signature.
    private func column(_ column: Int, bySignature rows: [[String]]) -> [[String]] {
        return rows.map { [$0[0], $0[column]] }.sorted { $0[0] < $1[0] }
    }

    private func localized(_ key: String, _ value: String) -> String {
        return Bundle.main.localizedString(forKey: key, value: value, table: nil)
    }

    private func xibElement(_ document: XMLDocument, _ xpath: String) throws -> XMLElement {
        let nodes = try document.nodes(forXPath: xpath)
        XCTAssertEqual(nodes.count, 1, xpath)
        return try XCTUnwrap(nodes.first as? XMLElement, xpath)
    }

    // MARK: - Names

    func testClassesAreRegisteredUnderTheirObjectiveCNames() throws {
        let delegateClass: AnyClass = try XCTUnwrap(NSClassFromString(delegateClassName))
        XCTAssertTrue(class_getSuperclass(delegateClass) === NSObject.self)
        XCTAssertTrue(class_conformsToProtocol(delegateClass, NSTableViewDataSource.self))
        XCTAssertTrue(class_conformsToProtocol(delegateClass, NSTableViewDelegate.self))
        let proxyClass: AnyClass = try XCTUnwrap(NSClassFromString(proxyClassName))
        XCTAssertTrue(class_getSuperclass(proxyClass) === NSObject.self)
    }

    // MARK: - The xib

    // iTermScriptInspector.xib creates the delegate as a custom object named
    // by its class, sets its _tableView outlet, makes it the table's data
    // source and delegate, and hands it to the inspector's
    // _registeredFunctionTableViewDelegate outlet. Every connection is made
    // with key-value coding by name. The xib's window is visible at launch, so
    // loading the nib would put it on screen; this reads the xib from the
    // source tree and makes each connection the way nib loading does.
    func testXibCreatesTheDelegateByNameAndConnectsItByKey() throws {
        let xibURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("sources/API/Base.lproj/iTermScriptInspector.xib")
        let document = try XMLDocument(contentsOf: xibURL, options: [])

        let object = try xibElement(document, "//customObject[@customClass='\(delegateClassName)']")
        XCTAssertNil(object.attribute(forName: "customModule"))
        let objectID = try XCTUnwrap(object.attribute(forName: "id")?.stringValue)

        // The outlets the object itself lists.
        let outlets = try object.nodes(forXPath: "connections/outlet").compactMap { $0 as? XMLElement }
        XCTAssertEqual(outlets.compactMap { $0.attribute(forName: "property")?.stringValue }, ["_tableView"])
        let tableViewID = try XCTUnwrap(outlets.first?.attribute(forName: "destination")?.stringValue)
        _ = try xibElement(document, "//tableView[@id='\(tableViewID)']")

        // Connections to the object from the table view and the File's Owner,
        // and no action aimed at it.
        let incoming = try document.nodes(forXPath: "//outlet[@destination='\(objectID)']")
            .compactMap { ($0 as? XMLElement)?.attribute(forName: "property")?.stringValue }
        XCTAssertEqual(incoming.sorted(), ["_registeredFunctionTableViewDelegate", "dataSource", "delegate"])
        XCTAssertEqual(try document.nodes(forXPath: "//action[@target='\(objectID)']").count, 0)
        let owner = try xibElement(document, "//customObject[@id='-2']")
        XCTAssertEqual(owner.attribute(forName: "customClass")?.stringValue, "iTermScriptInspector")

        // Make the object and the connections as nib loading would.
        let delegateClass = try XCTUnwrap(NSClassFromString(delegateClassName) as? NSObject.Type)
        let delegate = delegateClass.init()
        let tableView = RecordingTableView()
        delegate.setValue(tableView, forKey: "_tableView")
        XCTAssertTrue(try XCTUnwrap(delegate.value(forKey: "_tableView") as? NSTableView) === tableView)
        tableView.dataSource = try XCTUnwrap(delegate as? NSTableViewDataSource)
        tableView.delegate = try XCTUnwrap(delegate as? NSTableViewDelegate)
        let inspectorClass = try XCTUnwrap(NSClassFromString("iTermScriptInspector") as? NSWindowController.Type)
        let inspector = inspectorClass.init(window: nil)
        inspector.setValue(delegate, forKey: "_registeredFunctionTableViewDelegate")

        // The inspector's Reload button reaches the delegate through that
        // outlet, and the delegate reloads its rows and its table.
        try addSubscription("hello(name)")
        let reloadsBefore = tableView.reloadCount
        inspector.perform(NSSelectorFromString("reload:"), with: nil)
        XCTAssertEqual(tableView.reloadCount, reloadsBefore + 1)
        XCTAssertEqual(tableView.dataSource?.numberOfRows?(in: tableView), 1)
    }

    // MARK: - -awakeFromNib

    func testAwakeFromNibGivesTheTableTheInsetStyle() {
        let delegate = makeDelegate()
        let tableView = NSTableView()
        tableView.style = .plain
        delegate.setValue(tableView, forKey: "_tableView")
        delegate.awakeFromNib()
        XCTAssertEqual(tableView.style, .inset)
    }

    // MARK: - -init and the rows

    func testInitLoadsTheRegisteredFunctions() throws {
        try addSubscription("one()")
        try addSubscription("two(a, b)")
        let delegate = makeDelegate()
        XCTAssertEqual(try rowCount(delegate), 2)
        XCTAssertEqual(Set(try table(delegate).map { $0[0] }), ["one()", "two(a, b)"])
    }

    func testNumberOfRowsIsTheNumberOfRegisteredFunctions() throws {
        for signature in ["a()", "b()", "c()"] {
            try addSubscription(signature)
        }
        let delegate = makeDelegate()
        XCTAssertEqual(try rowCount(delegate), 3)
        try subscriptions().removeAllObjects()
        delegate.reload()
        XCTAssertEqual(try rowCount(delegate), 0)
    }

    // Before any script registers a function the helper has no subscription
    // dictionary at all, and the table is empty.
    func testNoSubscriptionDictionaryGivesNoRows() throws {
        let helper = try XCTUnwrap(iTermAPIHelper.sharedInstance())
        helper.setValue(nil, forKey: subscriptionsKey)
        XCTAssertEqual(try rowCount(makeDelegate()), 0)
    }

    // The rows are in the order of the dictionary's -allKeys, which for these
    // signatures is not sorted order.
    func testRowsFollowTheOrderOfTheDictionarysKeys() throws {
        let signatures = ["alpha()", "bravo(x)", "charlie(x, y)", "delta()", "echo(z)", "foxtrot()", "golf()"]
        for signature in signatures {
            try addSubscription(signature)
        }
        let keyOrder = try XCTUnwrap(try subscriptions().allKeys as? [String])
        XCTAssertNotEqual(keyOrder, keyOrder.sorted(), "the test needs keys whose order is not sorted")
        XCTAssertNotEqual(keyOrder, Array(keyOrder.sorted().reversed()), "the test needs keys whose order is not reverse sorted")
        XCTAssertEqual(try table(makeDelegate()).map { $0[0] }, keyOrder)
    }

    // MARK: - The columns

    func testEachColumnShowsItsOwnField() throws {
        try addSubscription("weather(city)", connectionKey: "connection-1", role: .sessionTitle)
        try addHistoryEntry(name: "Weather.py", websocketKey: "websocket-1", connectionKey: "connection-1")
        let delegate = makeDelegate()
        XCTAssertEqual(try text(delegate, column: "signature", row: 0), "weather(city)")
        XCTAssertEqual(try text(delegate, column: "role", row: 0),
                       localized("ScriptConsole.TitleProvider", "Title Provider"))
        XCTAssertEqual(try text(delegate, column: "script", row: 0), "Weather.py")
    }

    func testRoleColumnNamesWhatTheFunctionIsFor() throws {
        try addSubscription("generic()", role: .generic)
        try addSubscription("title()", role: .sessionTitle)
        try addSubscription("component()", role: .statusBarComponent)
        try addSubscription("menu()", role: .contextMenu)
        try addSubscription("norequest()", role: nil)
        let rows = try table(makeDelegate())
        XCTAssertEqual(column(1, bySignature: rows), [
            ["component()", localized("ScriptConsole.StatusBarComponent", "Status Bar Component")],
            ["generic()", "RPC"],
            ["menu()", localized("ScriptConsole.ContextMenuProvider", "Context Menu Provider")],
            ["norequest()", "RPC"],
            ["title()", localized("ScriptConsole.TitleProvider", "Title Provider")]
        ])
    }

    func testScriptColumnNamesTheHistoryEntryOfTheFunctionsConnection() throws {
        try addSubscription("first()", connectionKey: "connection-1")
        try addSubscription("second()", connectionKey: "connection-2")
        try addHistoryEntry(name: "First.py", websocketKey: "websocket-1", connectionKey: "connection-1")
        try addHistoryEntry(name: "Second.py", websocketKey: "websocket-2", connectionKey: "connection-2")
        let rows = try table(makeDelegate())
        XCTAssertEqual(column(2, bySignature: rows), [["first()", "First.py"], ["second()", "Second.py"]])
        XCTAssertEqual(Set(try fakeServer().requestedConnectionKeys.compactMap { $0 }),
                       ["connection-1", "connection-2"])
    }

    func testScriptColumnIsUnknownWithoutAHistoryEntry() throws {
        try addSubscription("unmapped()", connectionKey: "connection-9")
        try addSubscription("noconnection()", connectionKey: nil)
        let rows = try table(makeDelegate())
        let unknown = localized("ScriptConsole.UnknownScript", "Unknown")
        XCTAssertEqual(column(2, bySignature: rows), [["noconnection()", unknown], ["unmapped()", unknown]])
    }

    // MARK: - -tableView:viewForTableColumn:row:

    // With no view to reuse, the delegate makes a cell view holding a text
    // field whose identifier is the proxy's class name and the column's
    // identifier joined by an underscore, the identifier it asks the table for.
    func testNewCellViewHoldsATextFieldNamedForTheProxyClassAndColumn() throws {
        try addSubscription("hello(name)", role: .statusBarComponent)
        let delegate = makeDelegate()
        let tableView = RecordingTableView()
        let view = try cell(delegate, column: "role", row: 0, tableView: tableView)
        XCTAssertEqual(tableView.requestedIdentifiers, ["\(proxyClassName)_role"])
        let textField = try XCTUnwrap(view.textField)
        XCTAssertEqual(textField.identifier?.rawValue, "\(proxyClassName)_role")
        XCTAssertTrue(textField.superview === view)
        XCTAssertEqual(textField.stringValue, localized("ScriptConsole.StatusBarComponent", "Status Bar Component"))
        XCTAssertEqual(textField.font, NSFont.systemFont(ofSize: NSFont.systemFontSize))
        XCTAssertEqual(textField.frame, view.bounds)
        XCTAssertEqual(textField.autoresizingMask, [.width, .height])
        XCTAssertFalse(textField.isEditable)
        XCTAssertFalse(textField.isBezeled)
    }

    func testCellViewIsReusedFromTheTableUnderTheSameIdentifier() throws {
        try addSubscription("hello(name)")
        let delegate = makeDelegate()
        let tableView = RecordingTableView()
        let reusable = NSTableCellView()
        let reusableTextField = NSTextField(labelWithString: "old")
        reusable.textField = reusableTextField
        tableView.viewToMake = reusable

        let view = try cell(delegate, column: "signature", row: 0, tableView: tableView)

        XCTAssertTrue(view === reusable)
        XCTAssertTrue(view.textField === reusableTextField)
        XCTAssertEqual(reusableTextField.stringValue, "hello(name)")
        XCTAssertEqual(tableView.requestedIdentifiers, ["\(proxyClassName)_signature"])
        XCTAssertEqual(tableView.requestedOwners.count, 1)
        XCTAssertTrue((tableView.requestedOwners.first ?? nil) === delegate)
    }

    // MARK: - -reload

    func testReloadReadsTheFunctionsAgainAndReloadsTheTable() throws {
        let delegate = makeDelegate()
        let tableView = RecordingTableView()
        delegate.setValue(tableView, forKey: "_tableView")
        XCTAssertEqual(try rowCount(delegate), 0)

        try addSubscription("later()")
        XCTAssertEqual(try rowCount(delegate), 0)
        delegate.reload()

        XCTAssertEqual(tableView.reloadCount, 1)
        XCTAssertEqual(try table(delegate).map { $0[0] }, ["later()"])
    }
}
