//
//  iTermStatusBarKnobTextViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/30/18.
//

import AppKit

// The status bar setup's control for a text knob or an invocation knob: a
// label and a text field, loaded from iTermStatusBarKnobTextViewController.xib,
// with a help button after the text field when the knob has a help URL. For
// an invocation knob a function call suggester completes what the user types.
@objc(iTermStatusBarKnobTextViewController)
class iTermStatusBarKnobTextViewController: NSViewController {
    @IBOutlet var label: NSTextField?
    @IBOutlet var textField: NSTextField?

    // The text the field held when the user pressed Return. Once it is set
    // it is the knob's value, whatever the field shows afterwards.
    private var textOnReturn: String?

    // The function call suggester of an invocation knob. It becomes the
    // text field's delegate when the view loads and passes the delegate
    // calls it does not handle on to this controller.
    private var suggester: iTermFunctionCallTextFieldDelegate?

    private var helpURL: URL?
    private var helpButton: NSButton?

    // The text field's width, fixed when the view loads: the xib's width,
    // less room for the help button when it was added before then.
    private var textFieldWidth: CGFloat = 0

    // The view is loaded when it is first asked for, from the xib named after
    // the class.
    @objc
    convenience init() {
        self.init(nibName: nil, bundle: nil)
    }

    // For an invocation knob: the text field suggests function calls.
    @objc(initWithInvocationSuggester)
    convenience init(invocationSuggester: ()) {
        self.init(nibName: nil, bundle: nil)
        suggester = iTermFunctionCallTextFieldDelegate(pathSource: iTermVariableHistory.pathSource(for: .session),
                                                       passthrough: self,
                                                       functionsOnly: true)
    }

    override func viewDidLoad() {
        it_betaAssert(Thread.isMainThread, "The text knob's view loads on the main thread only")
        view.autoresizesSubviews = false
        if let suggester {
            textField?.delegate = suggester
        }
        textFieldWidth = textField?.frame.width ?? 0
        if helpURL != nil {
            textFieldWidth -= (helpButton?.frame.width ?? 0) - 4
        }
    }

    // The help button's action: opens the knob's help page in a browser.
    @objc(help:)
    func help(_ sender: Any?) {
        it_betaAssert(Thread.isMainThread, "The text knob's help button acts on the main thread only")
        NSWorkspace.shared.it_open(helpURL, target: nil, style: .tab, window: view.window)
    }

    // Return in the text field keeps the field's text as the value and ends
    // the sheet the knob is shown in, as its OK button would. Outside a
    // sheet only the text is kept.
    override func insertNewline(_ sender: Any?) {
        it_betaAssert(Thread.isMainThread, "The text knob handles key commands on the main thread only")
        // The text is read before anything else happens, because asking for
        // the parent view controller was seen to empty the text field.
        textOnReturn = textField?.stringValue
        guard let window = view.window else {
            return
        }
        window.sheetParent?.endSheet(window, returnCode: .OK)
    }

    // A key binding command typed in the text field, such as Return's
    // insertNewline:, is performed by this controller when it implements
    // it, and is otherwise left to the field editor.
    @objc(control:textView:doCommandBySelector:)
    func control(_ control: NSControl, textView fieldEditor: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if responds(to: commandSelector) {
            it_performNonObjectReturning(commandSelector, with: control)
            return true
        }
        return false
    }
}

extension iTermStatusBarKnobTextViewController: iTermStatusBarKnobViewController {
    // The text kept when the user pressed Return, or else the text field's
    // text. Before the view loads there is no text field and no value.
    func value() -> Any? {
        it_betaAssert(Thread.isMainThread, "The text knob's text field is read on the main thread only")
        return textOnReturn ?? textField?.stringValue
    }

    // Shows the value in the text field, and nil as empty text. The value is
    // not stored, so a value set before the view loads, when there is no text
    // field, is dropped. A knob's value is whatever JSON value a script gave
    // as its default, so it may be a number or some other object that is not
    // a string. Setting it as the field's object value shows the text the
    // field's cell makes from that object.
    func setValue(_ value: Any?) {
        it_betaAssert(Thread.isMainThread, "The text knob's text field is set on the main thread only")
        guard let value else {
            textField?.stringValue = ""
            return
        }
        textField?.objectValue = value
    }

    func setDescription(_ description: String, placeholder: String) {
        it_betaAssert(Thread.isMainThread, "The text knob's label is set on the main thread only")
        label?.stringValue = description
        textField?.placeholderString = placeholder
        sizeToFit()
    }

    // Sizes the label to its text at the left edge, moves the text field to
    // keep its distance from the label at the width fixed when the view
    // loaded, puts the help button four points after the field, and makes
    // the view end at the last of them. Before the view loads there are no
    // outlets, so the distance is measured as zero; reading `view` then
    // loads the view, and its width is zero.
    func sizeToFit() {
        it_betaAssert(Thread.isMainThread, "The text knob lays out its views on the main thread only")
        let marginBetweenLabelAndField = (textField?.frame.minX ?? 0) - (label?.frame.maxX ?? 0)

        label?.sizeToFit()
        if let label {
            var labelFrame = label.frame
            labelFrame.origin.x = 0
            label.frame = labelFrame
        }

        if let textField {
            var fieldFrame = textField.frame
            fieldFrame.origin.x = (label?.frame.maxX ?? 0) + marginBetweenLabelAndField
            fieldFrame.size.width = textFieldWidth
            textField.frame = fieldFrame
        }

        var maxX = textField?.frame.maxX ?? 0

        if let helpButton {
            helpButton.sizeToFit()
            helpButton.frame = NSRect(x: maxX + 4,
                                      y: -4,
                                      width: helpButton.frame.width,
                                      height: helpButton.frame.height)
            maxX = helpButton.frame.maxX
        }
        var viewFrame = view.frame
        viewFrame.size.width = maxX
        view.frame = viewFrame
    }

    // The text field's left edge, where the setup controller lines up the
    // controls of all the knobs. It is zero before the view loads.
    func controlOffset() -> CGFloat {
        it_betaAssert(Thread.isMainThread, "The text knob's text field is read on the main thread only")
        return textField?.frame.minX ?? 0
    }

    // Adds a help button that opens the URL. The setup controller calls this
    // before it loads the view, so adding the button loads it, and the text
    // field is then made narrower to leave room for the button.
    func setHelp(_ url: URL) {
        it_betaAssert(Thread.isMainThread, "The text knob's help button is made on the main thread only")
        helpURL = url

        let button = NSButton(frame: .zero)
        helpButton = button
        button.bezelStyle = .helpButton
        button.setButtonType(.momentaryPushIn)
        button.isBordered = true
        button.sizeToFit()
        button.target = self
        button.action = #selector(help(_:))
        button.title = ""
        view.addSubview(button)
    }
}
