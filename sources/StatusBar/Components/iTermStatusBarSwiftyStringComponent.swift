//
//  iTermStatusBarSwiftyStringComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/29/18.
//

import AppKit

// The key, in the component's knob values, of the interpolated string the component shows.
let iTermStatusBarSwiftyStringComponentExpressionKey = "expression"

// A status bar component (“Interpolated String”) showing the evaluation of a
// string with inline expressions. Profiles save its class name in status bar
// layouts, so the runtime name must not change. tmux integration's status
// bar components subclass it.
@objc(iTermStatusBarSwiftyStringComponent)
class iTermStatusBarSwiftyStringComponent: iTermStatusBarTextComponent {
    // Shown in place of the value when evaluation fails. The evaluator
    // passes the object the observer returned back to the observer, and only
    // this object, compared by identity, means that an error is being shown.
    // A value that merely equals it, such as an expression whose text is a
    // ladybug, is an ordinary value.
    private static let ladybug: NSString = "🐞"

    private var swiftyString: iTermSwiftyString?

    // Why the last evaluation failed, shown when the text field is clicked.
    // It is nil when the last evaluation succeeded.
    private var errorReason: String?

    private var storedValue = ""

    // The value shown: the evaluated string outside the setup UI, the
    // expression itself in the setup UI, and empty when evaluation gave
    // nothing.
    @objc var value: String {
        return storedValue
    }

    required init(configuration: [iTermStatusBarComponentConfigurationKey: Any],
                  scope: iTermVariableScope?) {
        super.init(configuration: configuration, scope: scope)
        updateWithKnobValues(self.configuration[.knobValues])
    }

    // The superclass's initializer decodes the configuration and then sends
    // init(configuration:scope:) to this object, so an unarchived component
    // evaluates its expression too.
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarSwiftyString.ShortDescription",
                      defaultValue: "Interpolated String",
                      comment: "Short description of the interpolated string status bar component")
    }

    override func statusBarComponentDetailedDescription() -> String {
        return String(localized: "StatusBarSwiftyString.DetailedDescription",
                      defaultValue: "Shows the evaluation of a string with inline expressions which may include session variables or the output of registered scripting functions",
                      comment: "Detailed description of the interpolated string status bar component")
    }

    override func statusBarComponentKnobs() -> [iTermStatusBarComponentKnob] {
        let expressionKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarSwiftyString.StringValueLabel",
                              defaultValue: "String Value:",
                              comment: "Label for the string value knob in the interpolated string status bar component"),
            type: .text,
            placeholder: String(localized: "StatusBarSwiftyString.StringValuePlaceholder",
                                defaultValue: "String with \\(expressions)",
                                comment: "Placeholder text for the string value knob in the interpolated string status bar component"),
            defaultValue: "",
            key: iTermStatusBarSwiftyStringComponentExpressionKey)
        return [expressionKnob] + super.statusBarComponentKnobs()
    }

    override class func statusBarComponentDefaultKnobs() -> [AnyHashable: Any] {
        var knobs = super.statusBarComponentDefaultKnobs()
        knobs[iTermStatusBarSwiftyStringComponentExpressionKey] = ""
        return knobs
    }

    // The expression as written, or a sample expression when it is empty.
    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        guard let expression = swiftyString?.swiftyString, !expression.isEmpty else {
            return "\\(expression)"
        }
        return expression
    }

    override func statusBarComponentCanStretch() -> Bool {
        return true
    }

    @objc(setStringValue:)
    private func setStringValue(_ newValue: String?) {
        storedValue = newValue ?? ""
        updateTextFieldIfNeeded()
    }

    override func statusBarComponentIsEmpty() -> Bool {
        return storedValue.isEmpty
    }

    // A single click of the primary button on the text field shows why the
    // last evaluation failed, if it did.
    override func newTextField() -> NSTextField {
        let textField = super.newTextField()
        let recognizer = NSClickGestureRecognizer()
        recognizer.buttonMask = 1
        recognizer.numberOfClicksRequired = 1
        recognizer.target = self
        recognizer.action = #selector(onClick(_:))
        textField.addGestureRecognizer(recognizer)
        return textField
    }

    @objc(onClick:)
    private func onClick(_ sender: Any?) {
        guard let errorReason else {
            return
        }
        iTermWarning.show(withTitle: errorReason,
                          actions: ["OK"],
                          accessory: nil,
                          identifier: "NoSyncInterpolatedStatusBarComponentError",
                          silenceable: .kiTermWarningTypePersistent,
                          heading: String(localized: "General.Error",
                                          defaultValue: "Error",
                                          comment: "Generic error heading"),
                          window: statusBarComponentView().window)
    }

    override var stringVariants: [String]? {
        return [storedValue]
    }

    // Outside the setup UI the expression is evaluated in the component's
    // scope and reevaluated when what it reads changes. In the setup UI it is
    // shown as written. A missing expression, or one that is not a string,
    // is empty.
    private func updateWithKnobValues(_ knobValues: Any?) {
        let expression = (knobValues as? NSDictionary)?[iTermStatusBarSwiftyStringComponentExpressionKey] as? String ?? ""
        if delegate?.statusBarComponentIs(inSetupUI: self) ?? false {
            swiftyString = iTermSwiftyStringPlaceholder(string: expression)
            setStringValue(expression)
        } else {
            let annotating = iTermAnnotatingSwiftyString(string: expression,
                                                         scope: scope,
                                                         sideEffectsAllowed: false,
                                                         observer: { [weak self] newValue, error in
                return self?.didEvaluateExpression(expression, result: newValue, error: error)
            })
            swiftyString = annotating
            setStringValue(annotating.evaluatedString)
        }
    }

    // Called with each new result of evaluation. When evaluation fails the
    // error is logged and kept for a click to show, and the ladybug is
    // returned in place of the result, which the evaluator then passes back
    // here as a result with no error.
    private func didEvaluateExpression(_ expression: String, result newValue: Any?, error: Error?) -> Any? {
        if let error {
            let format = String(localized: "StatusBarSwiftyString.EvaluationErrorFormat",
                                defaultValue: "Error while evaluating “%1$@”:\n%2$@",
                                comment: "Error message when an interpolated string fails to evaluate; first placeholder is the expression, second is the error")
            let message = String(format: format, expression, error.localizedDescription)
            iTermScriptHistoryEntry.global().addOutput(message, completion: {})
            errorReason = message
            return Self.ladybug
        }
        if (newValue as AnyObject?) !== Self.ladybug {
            errorReason = nil
        }
        setStringValue(newValue as? String)
        return newValue
    }

    override func statusBarComponentSetKnobValues(_ knobValues: [AnyHashable: Any]) {
        updateWithKnobValues(knobValues)
        super.statusBarComponentSetKnobValues(knobValues)
    }

    // A configuration with no knob values, or knob values that are not a
    // dictionary, has none.
    override func statusBarComponentKnobValues() -> [AnyHashable: Any] {
        return configuration[.knobValues] as? [AnyHashable: Any] ?? [:]
    }
}
