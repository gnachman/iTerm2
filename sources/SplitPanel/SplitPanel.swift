//
//  SplitPanel.swift
//  iTerm
//
//  Created by George Nachman on 8/18/11.
//  Copyright 2011 Georgetech. All rights reserved.
//

import AppKit

// The sheet that asks which profile to split the current pane with. It is the
// File's Owner of SplitPanel.xib, which holds a profile list, a prompt and the
// Split and Cancel buttons. PseudoTerminal calls
// showPanel(withParent:isVertical:), which shows the panel as a sheet on the
// parent's window, runs it modally and returns the GUID of the chosen
// profile, or nil when the user cancels.
//
// Split, Return in the profile list and a double click choose the selected
// profile; Cancel chooses none. Each of them stops the modal session.
@objc(SplitPanel)
class SplitPanel: NSWindowController, ProfileListViewDelegate {
    // The xib connects the controls by these key-value coding names.
    @IBOutlet @objc(label_) var labelField: NSTextField?
    @IBOutlet @objc(splitButton_) var splitButton: NSButton?
    @IBOutlet @objc(bookmarks_) var profileList: ProfileListView?

    // The window controller whose window the panel is shown on as a sheet.
    @objc var parent: NSWindowController?
    // Whether the split asked for is vertical. Only the prompt depends on it.
    @objc var isVertical = false
    // The GUID of the chosen profile, or nil when none was chosen.
    @objc var guid: String?

    // The prompt above the profile list. It is nil until the window is loaded.
    @objc var label: NSTextField? {
        return labelField
    }

    // Shows the panel as a sheet on the parent's window and runs it modally
    // until the user chooses a profile or cancels. Returns the chosen
    // profile's GUID, or nil when the user canceled. With no parent window
    // the panel runs as an ordinary modal window.
    @objc(showPanelWithParent:isVertical:)
    class func showPanel(withParent parent: NSWindowController?, isVertical vertical: Bool) -> String? {
        it_betaAssert(Thread.isMainThread, "+[SplitPanel showPanelWithParent:isVertical:] runs on the main thread only")
        let splitPanel = SplitPanel(windowNibName: "SplitPanel")
        // Loading the window connects the outlets, so the prompt can be set,
        // and disables the split button until a profile is selected.
        guard let panel = splitPanel.window else {
            it_betaAssert(false, "SplitPanel.xib did not load a window")
            return nil
        }
        splitPanel.parent = parent
        splitPanel.isVertical = vertical
        if vertical {
            splitPanel.label?.stringValue = String(localized: "SplitPanel.VerticalPrompt",
                                                   defaultValue: "Split current pane vertically with profile:",
                                                   comment: "Label prompting the user to pick a profile for a vertical split")
        } else {
            splitPanel.label?.stringValue = String(localized: "SplitPanel.HorizontalPrompt",
                                                   defaultValue: "Split current pane horizontally with profile:",
                                                   comment: "Label prompting the user to pick a profile for a horizontal split")
        }
        let parentWindow = parent?.window
        parentWindow?.beginSheet(panel) { _ in
            // This runs a turn of the run loop after the sheet ends, possibly
            // after the modal session below was aborted because the parent
            // closed. It stops the modal session only while the panel is
            // still the modal window, so that it never stops an unrelated
            // modal session that is running by then.
            if NSApplication.shared.modalWindow === splitPanel.window {
                NSApplication.shared.stopModal()
            }
        }

        if let parentWindow {
            iTermRunModalForWindowAbortingIfParentCloses(panel, parentWindow)
        } else {
            // With no parent window there is no sheet, and nothing whose
            // closing could leave the modal session running forever.
            NSApplication.shared.runModal(for: panel)
        }
        parentWindow?.endSheet(panel)
        panel.orderOut(nil)
        splitPanel.close()

        return splitPanel.guid
    }

    // The split button stays disabled until a profile is selected.
    override func windowDidLoad() {
        super.windowDidLoad()
        splitButton?.isEnabled = false
    }

    @objc(_close)
    func stopModalSession() {
        NSApplication.shared.stopModal()
    }

    // A did-end handler for sheets begun with AppKit's older
    // beginSheet:modalForWindow:modalDelegate:didEndSelector:contextInfo:.
    // It stops the modal session.
    @objc(sheetDidEnd:returnCode:contextInfo:)
    // SWIFT-MIGRATION-UNSAFE(system): AppKit's did-end selector convention passes the context as void *, so the parameter keeps the selector's type; it is never read.
    func sheetDidEnd(_ sheet: NSWindow?, returnCode: Int, contextInfo: UnsafeMutableRawPointer?) {
        stopModalSession()
    }

    @IBAction func cancel(_ sender: Any?) {
        guid = nil
        stopModalSession()
    }

    @IBAction func split(_ sender: Any?) {
        guid = profileList?.selectedGuid
        stopModalSession()
    }

    // MARK: - ProfileListViewDelegate

    // Only a ProfileListView sends these, passing itself as profileTable.
    func profileTableSelectionDidChange(_ profileTable: Any?) {
        splitButton?.isEnabled = (profileTable as? ProfileListView)?.selectedGuid != nil
    }

    func profileTableSelectionWillChange(_ profileTable: Any?) {
    }

    // Return or a double click in the list chooses the selected profile, if
    // there is one.
    func profileTableRowSelected(_ profileTable: Any?) {
        if let selectedGuid = profileList?.selectedGuid {
            guid = selectedGuid
            stopModalSession()
        }
    }
}
