//
//  CommandHistoryPopup.swift
//  iTerm
//
//  Created by George Nachman on 1/14/14.
//

import AppKit

/// One row of the command history popup: a command and the time it was last
/// used, if known.
@objc(CommandHistoryPopupEntry)
class CommandHistoryPopupEntry: PopupEntry {
    /// The command as it was entered. Assigning an NSMutableString from
    /// Objective-C stores a copy, so later changes to that string do not
    /// change the row.
    @objc var command: String?

    /// When the command was last used. Nil for a row made from a bare string.
    @objc var date: Date?
}

/// The popup that lists commands from the shell history, either opened on
/// request or shown automatically as the user types at a prompt
/// (“autocomplete”).
@objc(CommandHistoryPopupWindowController)
class CommandHistoryPopupWindowController: iTermPopupWindowController {
    /// The table, connected by the nib through key-value coding under the key
    /// `_tableView`.
    @IBOutlet var _tableView: NSTableView?

    /// When true, left and right arrows and other key commands are sent to the
    /// delegate and close the popup, as they always are in autocomplete mode.
    @objc var forwardKeyDown = false

    /// The length, in UTF-16 code units, of the partial command that was
    /// typed when the rows were last loaded.
    private var partialCommandLength = 0

    /// True for the popup shown automatically while typing at a prompt.
    private var autocomplete = false

    @objc(initForAutoComplete:)
    convenience init(forAutoComplete autocomplete: Bool) {
        it_betaAssert(Thread.isMainThread, "-[CommandHistoryPopupWindowController initForAutoComplete:] runs on the main thread only")
        self.init(windowNibName: "CommandHistoryPopup", tablePtr: nil, model: PopupModel())
        // Loading the window runs the superclass's -awakeFromNib, which asks
        // for footerString(), whose answer depends on autocomplete, so it
        // must be set first.
        self.autocomplete = autocomplete
        _ = window
        setTableView(_tableView)
    }

    deinit {
        _tableView?.delegate = nil
        _tableView?.dataSource = nil
    }

    /// Looks up history for a partial command. When `expand` is true this
    /// returns the most recent use of each matching command
    /// (iTermCommandHistoryCommandUseMO). When it is false it returns one
    /// entry per matching command (iTermCommandHistoryEntryMO), sorted by
    /// frecency.
    @objc(commandsForHost:partialCommand:expand:)
    func commands(forHost host: (any VT100RemoteHostReading)?,
                  partialCommand: String?,
                  expand: Bool) -> [Any]? {
        it_betaAssert(Thread.isMainThread, "-[CommandHistoryPopupWindowController commandsForHost:partialCommand:expand:] runs on the main thread only")
        let history = iTermShellHistoryController.sharedInstance()
        if expand {
            return history?.autocompleteSuggestions(withPartialCommand: partialCommand, onHost: host)
        }
        return history?.commandHistoryEntries(withPrefix: partialCommand, onHost: host)
    }

    /// Replaces the rows with `commands`, which may hold command uses, history
    /// entries and strings. A row made from a string gets `partialCommand` as
    /// its prefix and no date.
    @objc(loadCommands:partialCommand:sortChronologically:)
    func loadCommands(_ commands: [Any]?,
                      partialCommand: String?,
                      sortChronologically: Bool) {
        it_betaAssert(Thread.isMainThread, "-[CommandHistoryPopupWindowController loadCommands:partialCommand:sortChronologically:] runs on the main thread only")
        let unfilteredModel = unfilteredModel()
        unfilteredModel?.removeAllObjects()
        partialCommandLength = partialCommand?.utf16.count ?? 0
        var popupEntries = (commands ?? []).map { object in
            let popupEntry = CommandHistoryPopupEntry()
            if let commandUse = object as? iTermCommandHistoryCommandUseMO {
                popupEntry.command = commandUse.command
                popupEntry.date = Date(timeIntervalSinceReferenceDate: commandUse.time?.doubleValue ?? 0)
            } else if let string = object as? String {
                popupEntry.command = string
                popupEntry.prefix = partialCommand
                popupEntry.date = nil
            } else {
                let entry = object as? iTermCommandHistoryEntryMO
                popupEntry.command = entry?.command
                popupEntry.date = Date(timeIntervalSinceReferenceDate: entry?.timeOfLastUse?.doubleValue ?? 0)
            }
            popupEntry.mainValue = popupEntry.command
            return popupEntry
        }
        if sortChronologically {
            // Newest first. The sort is stable, so rows used at the same time
            // keep their order. Only rows made from strings lack a date, and
            // they are treated as tied with every other row.
            popupEntries.sort { lhs, rhs in
                guard let lhsDate = lhs.date, let rhsDate = rhs.date else {
                    return false
                }
                return lhsDate > rhsDate
            }
        }
        for popupEntry in popupEntries {
            unfilteredModel?.add(popupEntry)
        }
        reloadData(true)
    }

    /// The row shown at a table row, which depends on whether the list is
    /// drawn upside down. Nil only if the model holds something else, which
    /// this class never puts there.
    private func entry(atRow row: Int) -> CommandHistoryPopupEntry? {
        let index = convert(it_narrow(row, to: Int32.self))
        return model()?.object(at: it_narrow(index, to: UInt.self)) as? CommandHistoryPopupEntry
    }

    override func tableView(_ aTableView: NSTableView?,
                            objectValueFor aTableColumn: NSTableColumn?,
                            row rowIndex: Int) -> Any? {
        let entry = entry(atRow: rowIndex)
        guard aTableColumn?.identifier.rawValue == "date" else {
            return super.tableView(aTableView, objectValueFor: aTableColumn, row: rowIndex)
        }
        guard let date = entry?.date else {
            return ""
        }
        return DateFormatter.dateDifferenceString(from: date)
    }

    /// The text to insert for the selected row, or nil if the selected
    /// command doesn't begin with what has been typed.
    @objc func insertableString() -> String? {
        let entry = entry(atRow: _tableView?.selectedRow ?? 0)
        if !(entry?.prefix ?? "").isEmpty {
            return entry?.command
        }
        // The popup may not have reloaded since the last keystroke (for
        // example, when an autosuggestion after the cursor makes the session
        // ineligible for updates), so measure what's typed now rather than
        // trusting the length from the last load. Issue 13168.
        let typed = autocomplete ? delegate?.popupTypedCommand() : nil
        DLog("command=\(entry?.command ?? "(null)") typed=\(typed ?? "(null)") partialCommandLength=\(partialCommandLength)")
        // Lengths and offsets here are in UTF-16 code units, as in the rest of
        // the popup, so the command is handled as an NSString.
        guard let command = entry?.command as NSString? else {
            return nil
        }
        if let typed {
            // History matches prefixes case-insensitively, so match the same
            // way here and cut at the matched length, which can differ from
            // the typed length when case folding changes the length.
            let match = command.range(of: typed, options: [.anchored, .caseInsensitive])
            if match.location == NSNotFound {
                return nil
            }
            return command.substring(from: match.upperBound)
        }
        if command.length < partialCommandLength {
            return nil
        }
        return command.substring(from: partialCommandLength)
    }

    override func rowSelected(_ sender: Any?) {
        if (_tableView?.selectedRow ?? 0) >= 0 {
            guard let string = insertableString() else {
                DLog("Nothing to insert")
                super.rowSelected(sender)
                return
            }
            let flags = iTermApplication.shared()?.it_modifierFlags ?? []
            let modifiers = flags.intersection([.shift, .option])
            if !autocomplete || modifiers == .shift {
                delegate?.popupInsertText(string, popup: self)
                super.rowSelected(sender)
                return
            }
            if modifiers == .option {
                delegate?.popupInsertText(string + "\n", popup: self)
                super.rowSelected(sender)
                return
            }
        }
        delegate?.popupInsertText("\n", popup: self)
        super.rowSelected(sender)
    }

    override func previewCurrentRow() {
        guard (_tableView?.selectedRow ?? 0) >= 0, let string = insertableString() else {
            return
        }
        delegate?.popupPreview(string)
    }

    /// AppKit sends this for Option-Return. It selects the row like Return; rowSelected(_:) sees
    /// the Option key and, in autocomplete mode, adds a newline so the command runs.
    override func insertNewlineIgnoringFieldEditor(_ sender: Any?) {
        rowSelected(sender)
    }

    /// The hint shown below the rows, which only the autocomplete popup has.
    /// The superclass asks for it while the nib loads.
    @objc func footerString() -> String? {
        guard autocomplete else {
            return nil
        }
        return String(localized: "CommandHistoryPopup.Footer",
                      defaultValue: "Press ⇧⏎ or ⌥⏎ to send command.",
                      comment: "Hint at the bottom of the autocomplete popup")
    }

    /// The key-down event being handled, when this popup passes key presses
    /// on to its delegate instead of handling them itself; otherwise nil.
    private var keyDownToForward: NSEvent? {
        guard autocomplete || forwardKeyDown,
              let event = NSApp?.currentEvent,
              event.type == .keyDown else {
            return nil
        }
        return event
    }

    override func moveLeft(_ sender: Any?) {
        if let event = keyDownToForward {
            delegate?.popupKeyDown(event)
            closePopupWindow()
        }
    }

    override func moveRight(_ sender: Any?) {
        if let event = keyDownToForward {
            delegate?.popupKeyDown(event)
            closePopupWindow()
        }
    }

    override func doCommand(by selector: Selector) {
        if let event = keyDownToForward {
            // Control-C and such should go to the session.
            delegate?.popupKeyDown(event)
            closePopupWindow()
        } else {
            super.doCommand(by: selector)
        }
    }

    override func insertTab(_ sender: Any?) {
        guard autocomplete else {
            return
        }
        // Don't steal tab.
        _ = passKeyEventToDelegate(for: #selector(insertTab(_:)), string: "\t")
    }
}
