//
//  DirectoriesPopup.swift
//  iTerm
//
//  Created by George Nachman on 5/2/14.
//
//

import AppKit

// One row of the recent directories popup: a directory from the shell
// history, whose path is the row's main value.
@objc(DirectoriesPopupEntry)
class DirectoriesPopupEntry: PopupEntry {
    @objc var entry: iTermRecentDirectoryMO?
}

// The popup that lists the directories recently used on a host, most
// useful first, and inserts the chosen one's path.
@objc(DirectoriesPopupWindowController)
class DirectoriesPopupWindowController: iTermPopupWindowController {
    // DirectoriesPopup.xib connects these outlets by name.
    @IBOutlet var _tableView: NSTableView?
    @IBOutlet var _mainColumn: NSTableColumn?

    @objc convenience init() {
        self.init(windowNibName: "DirectoriesPopup", tablePtr: nil, model: PopupModel())
        // Reading the window loads the nib now, which connects the outlets,
        // so that the popup works as soon as the caller loads its data.
        _ = window
        it_assert(_tableView != nil && _mainColumn != nil,
                  "DirectoriesPopup.xib did not connect the table and its main column")
        setTableView(_tableView)
    }

    deinit {
        _tableView?.delegate = nil
        _tableView?.dataSource = nil
    }

    @objc(loadDirectoriesForHost:)
    func loadDirectories(forHost host: VT100RemoteHostReading?) {
        unfilteredModel()?.removeAllObjects()
        let directories = iTermShellHistoryController.sharedInstance()?.directoriesSortedByScore(onHost: host) ?? []
        for case let directory as iTermRecentDirectoryMO in directories {
            let popupEntry = DirectoriesPopupEntry()
            popupEntry.entry = directory
            popupEntry.mainValue = directory.path
            unfilteredModel()?.add(popupEntry)
        }
        reloadData(true)
    }

    override func tableView(_ aTableView: NSTableView?,
                            objectValueFor aTableColumn: NSTableColumn?,
                            row rowIndex: Int) -> Any? {
        if aTableColumn?.identifier.rawValue == "date" {
            // An entry with no directory counts as last used at the
            // reference date.
            let lastUse = entry(atRow: rowIndex)?.entry?.lastUse?.doubleValue ?? 0
            return DateFormatter.dateDifferenceString(from: Date(timeIntervalSinceReferenceDate: lastUse))
        }
        return super.tableView(aTableView, objectValueFor: aTableColumn, row: rowIndex)
    }

    override func rowSelected(_ sender: Any?) {
        guard let selectedRow = _tableView?.selectedRow, selectedRow >= 0 else {
            return
        }
        delegate?.popupInsertText(entry(atRow: selectedRow)?.entry?.path, popup: self)
        super.rowSelected(sender)
    }

    override func shrunk(toFit attributedString: NSAttributedString?,
                         in entry: PopupEntry?,
                         baseAttributes: [AnyHashable: Any]?) -> NSAttributedString? {
        let directory = (entry as? DirectoriesPopupEntry)?.entry
        let indexes = iTermShellHistoryController.sharedInstance()?.abbreviationSafeIndexes(inRecentDirectory: directory)
        return directory?.attributedString(for: _mainColumn,
                                           basedOn: attributedString,
                                           baseAttributes: baseAttributes,
                                           abbreviationSafeComponents: indexes)
    }

    override func truncatedMainValue(for entry: PopupEntry?) -> String? {
        // Directories are never truncated, since no path is unreasonably long.
        return (entry as? DirectoriesPopupEntry)?.entry?.path
    }

    override func shouldEscapeShellCharacters() -> Bool {
        return true
    }

    // The entry shown in a table row. When the popup is above the cursor the
    // rows are in reverse order, which convertIndex: accounts for. Only
    // loadDirectories(forHost:) fills the model, and only with
    // DirectoriesPopupEntry objects.
    private func entry(atRow row: Int) -> DirectoriesPopupEntry? {
        let index = convert(it_narrow(row, to: Int32.self))
        let object = model()?.object(at: it_narrow(index, to: UInt.self))
        it_assert(object == nil || object is DirectoriesPopupEntry,
                  "The directories popup's model holds something other than a DirectoriesPopupEntry")
        return object as? DirectoriesPopupEntry
    }
}
