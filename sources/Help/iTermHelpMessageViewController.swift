//
//  iTermHelpMessageViewController.swift
//  iTerm2
//
//  Created by George Nachman on 3/8/17.
//

import AppKit

// Shows one line of help text, for example in a popover. The view and its
// text field come from iTermHelpMessageViewController.xib, which connects
// the field to the outlet named _textField.
@objc(iTermHelpMessageViewController)
class iTermHelpMessageViewController: NSViewController {
    @IBOutlet @objc(_textField) private var textField: NSTextField?

    // Loads the view if needed, shows the message and resizes the text
    // field to fit it. A nil message is a programming error and stops the
    // app, because a text field cannot show a nil string.
    @objc(setMessage:)
    func setMessage(_ message: String?) {
        _ = view
        guard let textField else {
            return
        }
        guard let message else {
            it_fatalError("setMessage: was given nil")
        }
        textField.stringValue = message
        textField.sizeToFit()
    }
}
