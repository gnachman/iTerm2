//
//  iTermParameterPanelWindowController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/3/18.
//

import AppKit

// The sheet that asks for the value of a metasyntactic variable such as
// $$FOO$$ in a profile's command when a session is opened with that profile.
// The fields belong to that sheet.
@objc(iTermParameterPanelWindowController)
class iTermParameterPanelWindowController: NSWindowController {
    @IBOutlet var parameterName: NSTextField?
    @IBOutlet var parameterValue: NSTextField?
    @IBOutlet var parameterPrompt: NSTextField?

    private var canceledStorage = false

    // True when the sheet was dismissed by a button whose tag is 0 (Cancel).
    @objc var canceled: Bool {
        return canceledStorage
    }

    // Sent by the sheet's Cancel button (tag 0) and OK button (tag 1). Any
    // object that responds to -tag may be the sender, such as a menu item,
    // not only an NSControl. Swift does not check the type of an object
    // that Objective-C passes in, and reading NSControl's tag sends -tag as
    // an Objective-C message, so every such sender works. A nil sender
    // reads as tag 0 and counts as Cancel.
    @IBAction private func parameterPanelEnd(_ sender: NSControl?) {
        canceledStorage = (sender?.tag ?? 0) == 0
        NSApp.stopModal()
    }
}
