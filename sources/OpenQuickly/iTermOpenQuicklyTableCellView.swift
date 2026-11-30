//
//  iTermOpenQuicklyTableCellView.swift
//  iTerm2SharedARC
//

import AppKit

// A table cell view with a second line of text under the title. The
// prototype cell in iTermOpenQuicklyWindowController.xib connects
// detailTextField to that line.
@objc(iTermOpenQuicklyTableCellView)
class iTermOpenQuicklyTableCellView: NSTableCellView {
    @IBOutlet var detailTextField: NSTextField?
}
