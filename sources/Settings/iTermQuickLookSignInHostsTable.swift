//
//  iTermQuickLookSignInHostsTable.swift
//  iTerm2SharedARC
//
//  The list in the Quick Look settings sheet of hosts whose hover previews use the user’s
//  sign-ins (kPreferenceKeyQuickLookHoverSignInDomains). It has its own CRUD delegate because a
//  CRUD table’s undo state belongs to its delegate, and the sheet’s other table already uses the
//  sheet’s.
//

import AppKit

private struct QuickLookSignInHostRow: CRUDRow {
    var host: String

    func format(column: Int) -> CRUDFormatted {
        return .string(host)
    }
}

private final class QuickLookSignInHostDataProvider: CRUDDataProvider {
    weak var owner: iTermQuickLookSignInHostsTable?
    var hosts = iTermQuickLookSignInDomains.savedHosts() {
        didSet {
            iTermPreferences.setObject(hosts, forKey: kPreferenceKeyQuickLookHoverSignInDomains)
        }
    }

    var count: Int { hosts.count }
    var supportsReorder: Bool { false }
    var supportsInlineEditing: Bool { true }

    subscript(_ index: Int) -> CRUDRow {
        QuickLookSignInHostRow(host: hosts[index])
    }

    func delete(_ indexes: IndexSet) {
        hosts.remove(atOffsets: indexes)
    }

    func makeNew(completion: @escaping (Int) -> ()) {
        owner?.promptForNewHost(completion: completion)
    }

    func reorder(from sourceIndex: Int, to destinationIndex: Int) {
    }
}

final class iTermQuickLookSignInHostsTable: NSObject, CRUDTableViewControllerDelegate {
    typealias CRUDState = [String]

    private let dataProvider = QuickLookSignInHostDataProvider()
    private(set) var crudController: CRUDTableViewController<iTermQuickLookSignInHostsTable>?
    // The sheet, for prompts.
    weak var window: NSWindow?

    var crudState: CRUDState {
        get {
            dataProvider.hosts
        }
        set {
            dataProvider.hosts = newValue
        }
    }

    var isEnabled: Bool {
        get {
            crudController?.isEnabled ?? false
        }
        set {
            crudController?.isEnabled = newValue
        }
    }

    init(tableView: CompetentTableView, addRemove: NSSegmentedControl) {
        super.init()
        dataProvider.owner = self
        crudController = CRUDTableViewController(tableView: tableView,
                                                 addRemove: addRemove,
                                                 schema: CRUDSchema(columns: [CRUDColumn(type: .string)],
                                                                    dataProvider: dataProvider))
        crudController?.delegate = self
    }

    // MARK: - Adding hosts

    fileprivate func promptForNewHost(completion: @escaping (Int) -> ()) {
        guard let window else {
            return
        }
        let warning = iTermWarning()
        warning.heading = String(localized: "QuickLookSettings.AddSignInHostHeading",
                                 defaultValue: "Use Your Sign-Ins in Hover Previews",
                                 comment: "Heading of the dialog for adding a host whose Quick Look previews on hover use the user’s sign-ins (cookies)")
        warning.title = String(localized: "QuickLookSettings.AddSignInHostInfo",
                               defaultValue: "Enter a host, such as github.com. Previews of links to exactly that host, opened by resting the pointer on them, will send your cookies for it, so you stay signed in. List each subdomain separately.",
                               comment: "Explains the dialog for adding a host whose Quick Look previews on hover use the user’s sign-ins (cookies)")
        warning.actionLabels = [iTermLocalizedAdd(), iTermLocalizedCancel()]
        warning.cancelLabel = iTermLocalizedCancel()
        warning.warningType = .kiTermWarningTypePersistent
        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        // Localization unneeded
        textField.placeholderString = "github.com"
        warning.accessory = textField
        warning.remoteInputs = [.textInput(withIdentifier: "host",  // Localization unneeded
                                           label: nil,
                                           textField: textField)]
        warning.initialFirstResponder = textField
        warning.window = window
        warning.runModalAsync { [weak self] selection, _ in
            guard selection == .kiTermWarningSelection0 else {
                return
            }
            self?.add(input: textField.stringValue, completion: completion)
        }
    }

    private func showInvalidHost(_ input: String) {
        iTermWarning.show(withTitle: String(localized: "QuickLookSettings.InvalidSignInHost",
                                            defaultValue: "“\(input)” is not a host. Enter one like github.com, without wildcards.",
                                            comment: "Error shown when the user enters something that is not a host name in the list of hosts whose hover previews use their sign-ins; placeholder is what they entered"),
                          actions: [iTermLocalizedOK()],
                          identifier: nil,
                          silenceable: .kiTermWarningTypePersistent,
                          window: window)
    }

    private func add(input: String, completion: @escaping (Int) -> ()) {
        guard let host = iTermQuickLookSignInDomains.normalizedHost(input) else {
            showInvalidHost(input)
            return
        }
        if dataProvider.hosts.contains(host) {
            return
        }
        crudController?.undoable {
            let index = iTermQuickLookDomainAllowlist.insertionIndex(of: host, in: dataProvider.hosts)
            dataProvider.hosts.insert(host, at: index)
            completion(index)
        }
    }

    // MARK: - CRUDTableViewControllerDelegate

    func crudTableSelectionDidChange(_ sender: CRUDTableViewController<iTermQuickLookSignInHostsTable>,
                                     selectedRows: IndexSet) {
    }

    func crudTextFieldDidChange(_ sender: CRUDTableViewController<iTermQuickLookSignInHostsTable>,
                                row: Int,
                                column: Int,
                                newValue: String) {
        guard row < dataProvider.hosts.count else {
            return
        }
        guard let host = iTermQuickLookSignInDomains.normalizedHost(newValue) else {
            showInvalidHost(newValue)
            sender.reload(row: row)
            return
        }
        guard host != dataProvider.hosts[row] else {
            sender.reload(row: row)
            return
        }
        if dataProvider.hosts.contains(host) {
            // Already listed: editing this row into a duplicate removes it.
            _ = sender.undoable {
                dataProvider.hosts.remove(at: row)
            }
            sender.reload()
            return
        }
        sender.undoable {
            dataProvider.hosts[row] = host
        }
        sender.reload(row: row)
    }

    func crudDoubleClick(_ sender: CRUDTableViewController<iTermQuickLookSignInHostsTable>,
                         row: Int,
                         column: Int) {
    }
}
