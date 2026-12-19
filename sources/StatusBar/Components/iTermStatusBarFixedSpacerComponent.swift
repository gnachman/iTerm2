//
//  iTermStatusBarFixedSpacerComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/30/18.
//

import AppKit

// A status bar component that adds a fixed amount of empty space, optionally
// filled with a background color. Profiles save its class name, so the
// runtime name must not change.
@objc(iTermStatusBarFixedSpacerComponent)
class iTermStatusBarFixedSpacerComponent: iTermStatusBarBaseComponent {
    // The knob that holds the spacer's width in points. Profiles save it
    // under this key.
    private static let widthKnobKey = "iTermStatusBarFixedSpacerComponentWidthKnob"

    // The width used when the knob is missing or zero.
    private static let defaultWidth: CGFloat = 5

    private var view: NSView?

    // Read once, when the component is made. Later changes to the knob
    // values do not change it.
    private var width: CGFloat = 0

    required init(configuration: [iTermStatusBarComponentConfigurationKey: Any],
                  scope: iTermVariableScope?) {
        super.init(configuration: configuration, scope: scope)
        width = widthInDictionary(configuration[.knobValues] as? [AnyHashable: Any])
    }

    // The base class's decoder sends -initWithConfiguration:scope: to the
    // object being decoded, so the width is read there.
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    // The knob's value may be a number or a string; either is read as a
    // double. A missing value, or one equal to zero (negative zero
    // included), gives the default width. Not a number and infinity are kept.
    // A string is read with NSString's doubleValue, which reads a leading
    // number and ignores what follows (“7.5pt” gives 7.5) and gives 0 for
    // text that is not a number; Double(_:) would reject both.
    @objc(widthInDictionary:)
    private func widthInDictionary(_ knobValues: [AnyHashable: Any]?) -> CGFloat {
        let value: Double
        switch knobValues?[Self.widthKnobKey] {
        case let number as NSNumber:
            value = number.doubleValue
        case let string as NSString:
            value = string.doubleValue
        default:
            value = 0
        }
        return value == 0 ? Self.defaultWidth : value
    }

    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        return "╠══╣"
    }

    override func statusBarComponentShortDescription() -> String {
        return String(localized: "StatusBarFixedSpacer.ShortDescription",
                      defaultValue: "Fixed-size Spacer",
                      comment: "Name of a status bar component")
    }

    override func statusBarComponentDetailedDescription() -> String {
        return String(localized: "StatusBarFixedSpacer.DetailedDescription",
                      defaultValue: "Adds a fixed amount of space",
                      comment: "Description of the “Fixed-size Spacer” status bar component")
    }

    // The view is created on first use and reused afterward. Its width is
    // whatever statusBarComponentMinimumWidth() returns, which a subclass may
    // override, and its layer is filled with the background color.
    override func statusBarComponentView() -> NSView {
        if let view {
            return view
        }
        let newView = NSView(frame: NSRect(x: 0, y: 0, width: statusBarComponentMinimumWidth(), height: 0))
        view = newView
        newView.wantsLayer = true
        newView.layer?.backgroundColor = statusBarBackgroundColor?.cgColor
        return newView
    }

    override func statusBarComponentMinimumWidth() -> CGFloat {
        return width
    }

    // Returns the color from the component's own color knob, or, when it has
    // none, the layout's background color.
    override var statusBarBackgroundColor: NSColor? {
        let knobValues = configuration[.knobValues] as? [AnyHashable: Any]
        if let colorDictionary = knobValues?[iTermStatusBarSharedBackgroundColorKey] as? NSDictionary {
            return colorDictionary.colorValue()
        }
        return super.statusBarBackgroundColor
    }

    override func statusBarComponentKnobs() -> [iTermStatusBarComponentKnob] {
        let backgroundColorKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarKnob.Color",
                              defaultValue: "Color",
                              comment: "Label for a status bar component setting: the component’s color"),
            type: .color,
            placeholder: nil,
            defaultValue: nil,
            key: iTermStatusBarSharedBackgroundColorKey)
        // The default is an integer, as profiles have always saved it.
        let widthKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarFixedSpacer.Width",
                              defaultValue: "Width",
                              comment: "Label for a status bar component setting: the width of the spacer"),
            type: .double,
            placeholder: nil,
            defaultValue: NSNumber(value: 5),
            key: Self.widthKnobKey)
        return [backgroundColorKnob, widthKnob, newPriorityKnob()]
    }

    // Returns the base class's default knob values with the width set to the
    // integer 5 and the priority set to the default priority, a double.
    override class func statusBarComponentDefaultKnobs() -> [AnyHashable: Any] {
        var knobs = super.statusBarComponentDefaultKnobs()
        knobs[widthKnobKey] = NSNumber(value: 5)
        knobs[iTermStatusBarPriorityKey] = NSNumber(value: iTermStatusBarBaseComponentDefaultPriority)
        return knobs
    }
}
