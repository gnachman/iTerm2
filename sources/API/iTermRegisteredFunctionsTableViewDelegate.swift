//
//  iTermRegisteredFunctionsTableViewDelegate.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/5/19.
//

import AppKit

// One row of the Script Console inspector's table of registered functions:
// a function's signature, what it is for, and the name of the script that
// registered it.
@objc(iTermRegisteredFunctionProxy)
class iTermRegisteredFunctionProxy: NSObject {
    @objc let signature: String
    @objc let role: String
    @objc let script: String

    @objc(initWithSignature:role:script:)
    init(signature: String, role: String, script: String) {
        self.signature = signature
        self.role = role
        self.script = script
        super.init()
    }
}

// The data source and delegate of the table of functions that Python scripts
// have registered, in the Script Console's inspector. The inspector's xib
// creates it by its class name and connects its table view outlet.
@objc(iTermRegisteredFunctionsTableViewDelegate)
class iTermRegisteredFunctionsTableViewDelegate: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private var rows: [iTermRegisteredFunctionProxy] = []

    // The xib sets this outlet by the key "_tableView", which this name gives
    // the accessors -_tableView and -set_tableView:.
    @IBOutlet @objc(_tableView) var tableView: NSTableView?

    override init() {
        super.init()
        loadRows()
    }

    override func awakeFromNib() {
        tableView?.style = .inset
    }

    @objc private func loadRows() {
        guard let helper = iTermAPIHelper.sharedInstance() else {
            rows = []
            return
        }
        // -serverOriginatedRPCSubscriptions returns the helper's own
        // dictionary, and the rows are listed in the order of its keys.
        // Swift imports the result as a Swift dictionary, whose key order is
        // seeded per process, so the message is sent through the runtime to
        // keep the dictionary itself. The dictionary is nil until a script
        // first subscribes to a notification, and then there are no rows.
        let selector = #selector(iTermAPIHelper.serverOriginatedRPCSubscriptions)
        // SWIFT-MIGRATION-SHIM: iTermAPIHelper, still Objective-C, declares -serverOriginatedRPCSubscriptions with an NSDictionary result that Swift can call only by converting it; performSelector returns the object unretained.
        let subscriptions = helper.perform(selector)?.takeUnretainedValue() as? NSDictionary
        rows = (subscriptions?.allKeys ?? []).map { key in
            let subscription = subscriptions?.object(forKey: key) as? iTermTuple<AnyObject, ITMNotificationRequest>
            let registration: ITMRPCRegistrationRequest? = subscription?.secondObject?.rpcRegistrationRequest
            let role = Self.roleName(registration?.role)
            let connectionKey = subscription?.firstObject as? String
            let entry: iTermScriptHistoryEntry? = helper.scriptHistoryEntry(forConnectionKey: connectionKey)
            let script = entry?.name ?? NSLocalizedString("ScriptConsole.UnknownScript",
                                                          tableName: nil,
                                                          bundle: .main,
                                                          value: "Unknown",
                                                          comment: "Shown in place of the name of a Python script")
            // Every key is a signature string, so its description is the
            // signature itself.
            return iTermRegisteredFunctionProxy(signature: String(describing: key),
                                                role: role,
                                                script: script)
        }
    }

    // What a registered function is for, as the role column shows it. A
    // function with no registration request, or with a role this version does
    // not know, is shown as a plain RPC.
    private static func roleName(_ role: ITMRPCRegistrationRequest_Role?) -> String {
        switch role {
        case .sessionTitle?:
            return NSLocalizedString("ScriptConsole.TitleProvider",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Title Provider",
                                     comment: "What a function registered by a Python script is for; this one provides session titles")
        case .statusBarComponent?:
            return NSLocalizedString("ScriptConsole.StatusBarComponent",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Status Bar Component",
                                     comment: "What a function registered by a Python script is for")
        case .contextMenu?:
            return NSLocalizedString("ScriptConsole.ContextMenuProvider",
                                     tableName: nil,
                                     bundle: .main,
                                     value: "Context Menu Provider",
                                     comment: "What a function registered by a Python script is for; this one handles items in the context menu")
        default:
            return "RPC"
        }
    }

    @objc func reload() {
        loadRows()
        tableView?.reloadData()
    }

    // The table's columns are identified as "signature", "role" and "script".
    @objc(stringForProxy:columnIdentifier:)
    private func string(for proxy: iTermRegisteredFunctionProxy, columnIdentifier identifier: String) -> String {
        switch identifier {
        case "signature":
            return proxy.signature
        case "role":
            return proxy.role
        case "script":
            return proxy.script
        default:
            it_fatalError("Unknown column identifier \(identifier)")
        }
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        return rows.count
    }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let proxy = rows[row]
        // AppKit passes no column only for a full-width row, which this table
        // does not have. Without a column the identifier names no column of
        // the table, and string(for:columnIdentifier:) stops the app.
        let columnIdentifier = tableColumn?.identifier.rawValue ?? "(null)"
        let identifier = "\(NSStringFromClass(type(of: proxy)))_\(columnIdentifier)"
        let view: NSTableCellView
        if let reusable = tableView.makeView(withIdentifier: NSUserInterfaceItemIdentifier(identifier),
                                             owner: self) as? NSTableCellView {
            view = reusable
        } else {
            view = NSTableCellView()
            let textField = NSTextField.it_textFieldForTableView(withIdentifier: identifier)
            textField.font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
            view.textField = textField
            view.addSubview(textField)
            textField.frame = view.bounds
            textField.autoresizingMask = [.width, .height]
        }
        view.textField?.stringValue = string(for: proxy, columnIdentifier: columnIdentifier)
        return view
    }
}
