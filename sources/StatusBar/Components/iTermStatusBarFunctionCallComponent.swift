//
//  iTermStatusBarFunctionCallComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/9/18.
//

import AppKit

// A status bar component (“Call Script Function”) showing a button with a
// configured label. Pushing the button calls a configured function
// invocation, and a failed call is reported to the component's delegate.
// Profiles save its class name in status bar layouts, so the runtime name
// must not change.
@objc(iTermStatusBarFunctionCallComponent)
class iTermStatusBarFunctionCallComponent: iTermStatusBarBaseComponent {
    // The keys of the component's knobs. Profiles save the knob values under
    // these keys.
    private static let invocationKey = "function invocation"
    private static let labelKey = "label"
    private static let timeoutKey = "timeout"

    // The domain of the errors the component reports itself, as opposed to
    // the errors of the function it calls.
    static let errorDomain = "com.iterm2.status-bar-function-call"

    // The codes of the errors in `errorDomain`.
    enum ErrorCode: Int {
        // The button has no function call to make.
        case noInvocation = 1
    }

    // The button shown in the status bar, made the first time the view is
    // asked for.
    private var button: NSButton?

    // A button that is never shown, used to measure the width the title
    // needs.
    private var measuringButton: NSButton?

    // The saved knob values. A configuration with no knob values, or knob
    // values that are not a dictionary, has none.
    private var knobValues: [AnyHashable: Any]? {
        return configuration[.knobValues] as? [AnyHashable: Any]
    }

    // The configured label, or nil when there is none or it is not a string.
    private var label: String? {
        return knobValues?[Self.labelKey] as? String
    }

    override func statusBarComponentKnobs() -> [iTermStatusBarComponentKnob] {
        let labelKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarFunctionCall.Label",
                              defaultValue: "Label:",
                              comment: "Label for a status bar component setting: the text on the button"),
            type: .text,
            placeholder: String(localized: "StatusBarFunctionCall.LabelPlaceholder",
                                defaultValue: "Button Label",
                                comment: "Placeholder in the field for the text on a status bar button"),
            defaultValue: nil,
            key: Self.labelKey)
        let invocationKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarFunctionCall.Invocation",
                              defaultValue: "Function call:",
                              comment: "Label for a status bar component setting: the script function to call"),
            type: .invocation,
            placeholder: #"foo(bar: "baz")"#,
            defaultValue: nil,
            key: Self.invocationKey)
        let timeoutKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarFunctionCall.Timeout",
                              defaultValue: "Timeout (seconds):",
                              comment: "Label for a status bar component setting: how long to wait for the script function"),
            type: .double,
            placeholder: nil,
            defaultValue: type(of: self).statusBarComponentDefaultKnobs()[Self.timeoutKey],
            key: Self.timeoutKey)
        let backgroundColorKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarAttributedText.BackgroundColorLabel",
                              defaultValue: "Background Color:",
                              comment: "Label for the background color knob in the attributed text status bar component"),
            type: .color,
            placeholder: nil,
            defaultValue: nil,
            key: iTermStatusBarSharedBackgroundColorKey)
        let textColorKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarAttributedText.TextColorLabel",
                              defaultValue: "Text Color:",
                              comment: "Label for the text color knob in the attributed text status bar component"),
            type: .color,
            placeholder: nil,
            defaultValue: nil,
            key: iTermStatusBarSharedTextColorKey)
        return [labelKnob, invocationKnob, timeoutKnob, backgroundColorKnob, textColorKnob] + super.statusBarComponentKnobs()
    }

    // The base component's defaults with a timeout of 5 seconds.
    override class func statusBarComponentDefaultKnobs() -> [AnyHashable: Any] {
        var knobs = super.statusBarComponentDefaultKnobs()
        knobs[timeoutKey] = NSNumber(value: 5)
        return knobs
    }

    // The button's title: the label, or nothing when there is no label,
    // left aligned, truncated at its tail, and in the text color when there
    // is one.
    private var attributedString: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = .left
        style.lineBreakMode = .byTruncatingTail

        var attributes: [NSAttributedString.Key: Any] = [.paragraphStyle: style]
        if let textColor {
            attributes[.foregroundColor] = textColor
        }
        return NSAttributedString(string: label ?? "", attributes: attributes)
    }

    // Makes a borderless button showing the title in the background color,
    // which sends -buttonPushed: to the component, sized to fit the title.
    private func newButton() -> NSButton {
        let button = NSButton(frame: .zero)
        button.controlSize = .regular
        button.attributedTitle = attributedString
        button.bezelColor = backgroundColor
        button.isBordered = false
        button.setButtonType(.momentaryLight)
        button.bezelStyle = .rounded
        button.target = self
        button.action = #selector(buttonPushed(_:))
        button.sizeToFit()
        return button
    }

    // The color of a saved color knob, or nil when the knob is missing or
    // is not a color dictionary.
    private func color(forKnob key: String) -> NSColor? {
        return (knobValues?[key] as? NSDictionary)?.colorValue()
    }

    // The background color knob's color, or else the layout's background
    // color.
    private var backgroundColor: NSColor? {
        return color(forKnob: iTermStatusBarSharedBackgroundColorKey) ?? super.statusBarBackgroundColor
    }

    // The text color knob's color, or else the layout's default text color,
    // or else the delegate's default text color.
    private var textColor: NSColor? {
        return color(forKnob: iTermStatusBarSharedTextColorKey) ?? defaultTextColor ?? delegate?.statusBarComponentDefaultTextColor()
    }

    override func statusBarTextColor() -> NSColor? {
        return textColor
    }

    override var statusBarBackgroundColor: NSColor? {
        return backgroundColor
    }

    // Retitles the button, if it has been made, with the current label and
    // text color.
    override func statusBarDefaultTextColorDidChange() {
        button?.attributedTitle = attributedString
    }

    // Gives the button, if it has been made, the current background color.
    override func statusBarTerminalBackgroundColorDidChange() {
        button?.bezelColor = backgroundColor
    }

    // The button's width, or 0 before the view is made.
    override func statusBarComponentPreferredWidth() -> CGFloat {
        return button?.frame.width ?? 0
    }

    // The button keeps the width that fits its title, whatever width it is
    // offered.
    override func statusBarComponentSizeView(_ view: NSView, toFitWidth width: CGFloat) {
        button?.sizeToFit()
    }

    // The width a button needs for the current title. It is measured with a
    // button of its own, so the shown button is neither made nor changed.
    override func statusBarComponentMinimumWidth() -> CGFloat {
        let measuringButton = self.measuringButton ?? newButton()
        self.measuringButton = measuringButton
        measuringButton.attributedTitle = attributedString
        measuringButton.sizeToFit()
        return measuringButton.frame.width
    }

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarFunctionCall.ShortDescription",
                      defaultValue: "Call Script Function",
                      comment: "Name of a status bar component")
    }

    override func statusBarComponentCanStretch() -> Bool {
        return false
    }

    override func statusBarComponentDetailedDescription() -> String {
        return String(localized: "StatusBarFunctionCall.DetailedDescription",
                      defaultValue: "Adds a button that invokes a script function with a user-provided invocation.",
                      comment: "Description of the “Call Script Function” status bar component")
    }

    // The label, or a sample invocation when there is no label or it is
    // empty.
    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        if let label, !label.isEmpty {
            return label
        }
        return #"foo(bar: "baz")"#
    }

    override func statusBarComponentVerticalOffset() -> CGFloat {
        return 0.5
    }

    // The view is the button, made the first time it is asked for and kept.
    override func statusBarComponentView() -> NSView {
        if let button {
            return button
        }
        let newButton = newButton()
        button = newButton
        return newButton
    }

    // MARK: - Actions

    // The button's action. It calls the configured invocation in the
    // component's scope, with side effects allowed and the timeout knob's
    // number of seconds as its timeout. A missing knob gives a timeout of 0,
    // with which the call is evaluated synchronously and has no timer. The
    // knob may hold a number or a string; either is read as a double. A
    // failed call is reported to the delegate, with the
    // label as its origin. The completion holds the component strongly, so a
    // failure is reported even when nothing else keeps the component alive
    // by the time the call finishes. When no function call is configured
    // (the knob is missing or holds only whitespace), nothing is called and
    // the delegate is told so, with an empty invocation.
    @objc(buttonPushed:)
    func buttonPushed(_ sender: Any?) {
        guard let invocation = knobValues?[Self.invocationKey] as? String,
              !invocation.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            reportMissingInvocation()
            return
        }
        let timeout: TimeInterval
        switch knobValues?[Self.timeoutKey] {
        case let number as NSNumber:
            timeout = number.doubleValue
        case let string as NSString:
            timeout = string.doubleValue
        default:
            timeout = 0
        }
        iTermScriptFunctionCall.callFunction(invocation,
                                             timeout: timeout,
                                             sideEffectsAllowed: true,
                                             scope: scope,
                                             retainSelf: true) { _, error, _ in
            guard let error else {
                return
            }
            self.delegate?.statusBarComponent(self,
                                              reportScriptingError: error,
                                              forInvocation: invocation,
                                              origin: self.label ?? "")
        }
    }

    // Tells the delegate that the button has no function call to make, with
    // the label as the origin.
    private func reportMissingInvocation() {
        let message = String(localized: "StatusBarFunctionCall.NoInvocation",
                             defaultValue: "No function call is configured for this button.",
                             comment: "Error shown when a “Call Script Function” status bar button is clicked and its “Function call” setting is empty")
        let error = NSError(domain: Self.errorDomain,
                            code: ErrorCode.noInvocation.rawValue,
                            userInfo: [NSLocalizedDescriptionKey: message])
        delegate?.statusBarComponent(self,
                                     reportScriptingError: error,
                                     forInvocation: "",
                                     origin: label ?? "")
    }
}
