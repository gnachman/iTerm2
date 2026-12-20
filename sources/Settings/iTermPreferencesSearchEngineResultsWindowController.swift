//
//  iTermPreferencesSearchEngineResultsWindowController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/28/19.
//

import AppKit

// The results panel's delegate. The panel tells it when the user selects a row,
// or clears the selection, and when the user chooses a row.
@objc(iTermPreferencesSearchEngineResultsWindowControllerDelegate)
protocol iTermPreferencesSearchEngineResultsWindowControllerDelegate: NSObjectProtocol {
    // The selection moved to another document, or to none (nil).
    @objc(preferencesSearchEngineResultsDidSelectDocument:)
    func preferencesSearchEngineResultsDidSelect(_ document: iTermPreferencesSearchDocument?)

    // The user chose a document, by clicking its row or by pressing Return.
    @objc(preferencesSearchEngineResultsDidActivateDocument:)
    func preferencesSearchEngineResultsDidActivate(_ document: iTermPreferencesSearchDocument)
}

// The panel of search results that the classic Settings window shows under its
// search field: a table with one row per matching settings document. It is the
// File's Owner of iTermPreferencesSearchEngineResultsWindowController.xib. The
// panel grows downward to fit up to twenty rows, keeping its top edge in place,
// and is made fully transparent while there are no results. The search field
// forwards its arrow keys and Return key here through moveDown(_:), moveUp(_:)
// and insertNewline(_:).
@objc(iTermPreferencesSearchEngineResultsWindowController)
class iTermPreferencesSearchEngineResultsWindowController: NSWindowController, NSTableViewDelegate, NSTableViewDataSource {
    // The panel never shows more rows than this; further results scroll.
    private static let maximumVisibleRows = 20
    private static let resultViewIdentifier = NSUserInterfaceItemIdentifier("Search Result")

    // The xib connects these by their key-value coding names.
    @IBOutlet @objc(_tableView) var tableView: NSTableView?
    @IBOutlet @objc(_visualEffectView) var visualEffectView: NSVisualEffectView?

    @objc weak var delegate: iTermPreferencesSearchEngineResultsWindowControllerDelegate?

    // The results, in the order the table shows them. Assigning them reloads
    // the table, resizes the panel, and shows or hides it. Reading the panel's
    // frame loads the window from the nib if it was not loaded yet.
    @objc var documents: [iTermPreferencesSearchDocument] = [] {
        didSet {
            tableView?.reloadData()
            updateFrameAndAlpha()
        }
    }

    // The document in the table's selected row, or nil when no row is
    // selected. Before the window loads there is no table, and so no
    // selection.
    @objc var selectedDocument: iTermPreferencesSearchDocument? {
        guard let tableView else {
            return nil
        }
        let row = tableView.selectedRow
        if row < 0 {
            return nil
        }
        return documents[row]
    }

    override func windowDidLoad() {
        visualEffectView?.material = .contentBackground
        window?.isOpaque = false
        window?.backgroundColor = .clear
        updateFrameAndAlpha()
    }

    // Sizes the panel to show one row per document, up to the maximum, by
    // moving its bottom edge, and makes it opaque, or makes it fully
    // transparent when there are no documents.
    private func updateFrameAndAlpha() {
        // Reading the window first loads it from the nib, which connects the
        // table view outlet read below.
        var frame = window?.frame ?? .zero
        let rowsToShow = min(documents.count, Self.maximumVisibleRows)
        let rowHeight = tableView?.rowHeight ?? 0
        let spacing = tableView?.intercellSpacing.height ?? 0
        let desiredTableViewHeight = (rowHeight + spacing) * CGFloat(rowsToShow)
        let scrollView = tableView?.enclosingScrollView
        let verticalScrollerClass: AnyClass? = scrollView?.verticalScroller.map { type(of: $0) }
        let desiredContentHeight = NSScrollView.frameSize(forContentSize: NSSize(width: 100, height: desiredTableViewHeight),
                                                          horizontalScrollerClass: nil,
                                                          verticalScrollerClass: verticalScrollerClass,
                                                          borderType: scrollView?.borderType ?? .noBorder,
                                                          controlSize: .regular,
                                                          scrollerStyle: scrollView?.scrollerStyle ?? .legacy).height
        let desiredHeight = NSPanel.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 100, height: desiredContentHeight),
                                              styleMask: window?.styleMask ?? []).height
        if documents.isEmpty {
            window?.alphaValue = 0
            return
        }
        let wasVisible = window?.alphaValue == 1
        if frame.size.height != desiredHeight {
            let changeInHeight = desiredHeight - frame.size.height
            frame.size.height = desiredHeight
            frame.origin.y -= changeInHeight
            window?.setFrame(frame, display: true, animate: false)
        }
        if !wasVisible {
            window?.alphaValue = 1
        }
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        return documents.count
    }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let view: NSTextField
        if let reused = tableView.makeView(withIdentifier: Self.resultViewIdentifier, owner: self) as? NSTextField {
            view = reused
        } else {
            view = NSTextField.it_textFieldForTableView(withIdentifier: Self.resultViewIdentifier.rawValue)
            view.lineBreakMode = .byTruncatingTail
        }
        view.stringValue = documents[row].displayName
        return view
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        delegate?.preferencesSearchEngineResultsDidSelect(selectedDocument)
    }

    // MARK: - Actions

    // The table's action, sent when a row is clicked. Activates the selected
    // document, if any.
    @IBAction func action(_ sender: Any?) {
        guard let tableView else {
            return
        }
        let row = tableView.selectedRow
        if row >= 0 {
            delegate?.preferencesSearchEngineResultsDidActivate(documents[row])
        }
    }

    // Selects the next row, or the first row when none is selected.
    override func moveDown(_ sender: Any?) {
        guard let tableView else {
            return
        }
        let row = tableView.selectedRow + 1
        if row < documents.count {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
        }
    }

    // Selects the previous row. Does nothing when the first row or no row is
    // selected.
    override func moveUp(_ sender: Any?) {
        guard let tableView else {
            return
        }
        let row = tableView.selectedRow - 1
        if row >= 0 {
            tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            tableView.scrollRowToVisible(row)
        }
    }

    // Activates the selected document, as clicking its row does.
    override func insertNewline(_ sender: Any?) {
        action(sender)
    }
}
