//
//  PopoverHelpButton.swift
//  iTerm2
//
//  Created by George Nachman on 12/18/24.
//

import AppKit

@objc(iTermPopoverHelpButton)
@IBDesignable
class PopoverHelpButton: NSButton {
    @IBInspectable var helpText: String = ""
    /// Makes the text when the button is clicked, for text that's costly to make (such as one
    /// naming a place in Settings, which may load the Settings window). Used instead of helpText.
    private var makeHelpText: (() -> String)?

    @objc
    convenience init(helpText: String) {
        self.init(makeHelpText: nil)
        self.helpText = helpText
    }

    init(makeHelpText: (() -> String)?) {
        self.makeHelpText = makeHelpText
        super.init(frame: .zero)
        bezelStyle = .helpButton
        setButtonType(.momentaryPushIn)
        isBordered = true
        target = self
        action = #selector(clicked(_:))
        title = ""
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self
        action = #selector(clicked(_:))
        title = ""
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
    
    /// The text a click shows.
    var currentHelpText: String {
        makeHelpText?() ?? helpText
    }

    @objc
    private func clicked(_ sender: Any?) {
    }

    override func sendAction(_ action: Selector?, to target: Any?) -> Bool {
        it_showWarning(withMarkdown: currentHelpText)
        return super.sendAction(action, to: target)
    }
}
