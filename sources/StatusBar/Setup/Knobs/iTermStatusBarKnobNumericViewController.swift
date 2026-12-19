//
//  iTermStatusBarKnobNumericViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/30/18.
//

import AppKit

// The status bar setup's control for a number knob: a label, a text field and
// a stepper, loaded from iTermStatusBarKnobNumericViewController.xib. The
// knob's value is normally a number. The text field shows infinity with the
// infinity sign, and the stepper and the text field follow each other.
@objc(iTermStatusBarKnobNumericViewController)
class iTermStatusBarKnobNumericViewController: NSViewController {
    @IBOutlet var label: NSTextField?
    @IBOutlet var textField: NSTextField?
    @IBOutlet var stepper: NSStepper?

    // The knob's value: the object last given to setValue(_:), or the number
    // the stepper or the text field last produced. It is kept as it was
    // given, so -value returns the same object.
    private var storedValue: Any?

    // A value set before the view loads is shown again here, while the
    // stepper still has the xib's range of 0 to 100. The stepper's limits are
    // removed only afterwards, so the stepper keeps a value outside that
    // range clamped until the value is set again.
    override func viewDidLoad() {
        it_betaAssert(Thread.isMainThread, "The numeric knob's view loads on the main thread only")
        view.autoresizesSubviews = false
        setValue(storedValue)
        stepper?.maxValue = .infinity
        stepper?.minValue = -.infinity
    }

    // The stepper and the text field both send this action, the text field
    // when editing ends. The sender's number becomes the value.
    @IBAction func stepperAction(_ sender: Any?) {
        it_betaAssert(Thread.isMainThread, "The numeric knob's controls send actions on the main thread only")
        setValue(NSNumber(value: (sender as? NSControl)?.doubleValue ?? 0))
    }

    // Return in the text field ends the sheet the knob is shown in, as its
    // OK button would. Outside a sheet it does nothing.
    override func insertNewline(_ sender: Any?) {
        it_betaAssert(Thread.isMainThread, "The numeric knob handles key commands on the main thread only")
        guard let window = view.window else {
            return
        }
        window.sheetParent?.endSheet(window, returnCode: .OK)
    }

    // The number a value stands for. A knob's value comes from the knob's
    // default or from the status bar component's saved configuration. It is
    // a number unless a script declared its knob's default as a string, which
    // is read as -[NSString doubleValue] reads it. Nil stands for zero. Any
    // other kind of object has no number, and the app stops rather than
    // guess one.
    private static func doubleValue(of value: Any?) -> Double {
        switch value {
        case nil:
            return 0
        case let number as NSNumber:
            return number.doubleValue
        case let string as NSString:
            return string.doubleValue
        case let other?:
            it_fatalError("A numeric knob's value must be a number or a string, not a \(type(of: other))")
        }
    }
}

extension iTermStatusBarKnobNumericViewController: iTermStatusBarKnobViewController {
    // The value exactly as it was given or produced, or nil before anything
    // set it.
    func value() -> Any? {
        return storedValue
    }

    // Keeps the value and shows its number in the stepper and the text
    // field. Before the view loads there are no controls, and the value is
    // shown when it loads.
    func setValue(_ value: Any?) {
        it_betaAssert(Thread.isMainThread, "The numeric knob's value is set on the main thread only")
        storedValue = value
        let number = Self.doubleValue(of: value)
        stepper?.doubleValue = number
        if number == .infinity {
            // Localization unneeded
            textField?.stringValue = "∞"
        } else if number == -.infinity {
            // Localization unneeded
            textField?.stringValue = "-∞"
        } else {
            textField?.doubleValue = number
        }
    }

    // A numeric knob has no placeholder, so the placeholder is ignored.
    func setDescription(_ description: String, placeholder _: String) {
        it_betaAssert(Thread.isMainThread, "The numeric knob's label is set on the main thread only")
        label?.stringValue = description
        sizeToFit()
    }

    // Sizes the label to its text, moves the text field and the stepper to
    // keep their distances from what is to their left, and makes the view
    // end at the stepper's right edge. Before the view loads there are no
    // outlets, so the distances are measured as zero; reading `view` then
    // loads the view, and its width comes from the loaded stepper.
    func sizeToFit() {
        it_betaAssert(Thread.isMainThread, "The numeric knob lays out its views on the main thread only")
        let marginBetweenLabelAndField = (textField?.frame.minX ?? 0) - (label?.frame.maxX ?? 0)
        let marginBetweenTextFieldAndStepper = (stepper?.frame.minX ?? 0) - (textField?.frame.maxX ?? 0)

        label?.sizeToFit()
        // Assigning the label's frame back to itself moves nothing, but it
        // tells key-value observers of the label's frame that the frame was
        // set.
        if let label {
            let labelFrame = label.frame
            label.frame = labelFrame
        }

        if let textField {
            var fieldFrame = textField.frame
            fieldFrame.origin.x = (label?.frame.maxX ?? 0) + marginBetweenLabelAndField
            textField.frame = fieldFrame
        }

        if let stepper {
            var stepperFrame = stepper.frame
            stepperFrame.origin.x = (textField?.frame.maxX ?? 0) + marginBetweenTextFieldAndStepper
            stepper.frame = stepperFrame
        }

        var viewFrame = view.frame
        viewFrame.size.width = stepper?.frame.maxX ?? 0
        view.frame = viewFrame
    }

    // The text field's left edge, where the setup controller lines up the
    // controls of all the knobs. It is zero before the view loads.
    func controlOffset() -> CGFloat {
        it_betaAssert(Thread.isMainThread, "The numeric knob's text field is read on the main thread only")
        return textField?.frame.minX ?? 0
    }

    // No numeric knob has a help link, and this control has nowhere to show
    // one.
    func setHelp(_ url: URL) {
        it_fatalError("A numeric knob does not support a help URL")
    }
}

extension iTermStatusBarKnobNumericViewController: NSControlTextEditingDelegate {
    // Each change to the text field's text makes its number the value and
    // moves the stepper to it, but leaves the text as the user typed it.
    // The text is read in the user's locale, and the infinity signs are
    // understood.
    func controlTextDidChange(_ obj: Notification) {
        it_betaAssert(Thread.isMainThread, "The numeric knob's text field changes on the main thread only")
        let text = (obj.object as? NSControl)?.stringValue
        let safeValue = NSNumber(value: text.map { ($0 as NSString).it_localizedDoubleValue() } ?? 0)
        storedValue = safeValue
        stepper?.doubleValue = safeValue.doubleValue
    }

    // When editing ends the text field shows the value as a number, which
    // replaces whatever text the user left that is not one.
    func controlTextDidEndEditing(_ obj: Notification) {
        it_betaAssert(Thread.isMainThread, "The numeric knob's text field ends editing on the main thread only")
        (obj.object as? NSControl)?.doubleValue = Self.doubleValue(of: storedValue)
    }

    // A key binding command typed in the text field, such as Return's
    // insertNewline:, is performed by this controller when it implements
    // it, and is otherwise left to the field editor.
    func control(_ control: NSControl, textView fieldEditor: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if responds(to: commandSelector) {
            it_performNonObjectReturning(commandSelector, with: control)
            return true
        }
        return false
    }
}
