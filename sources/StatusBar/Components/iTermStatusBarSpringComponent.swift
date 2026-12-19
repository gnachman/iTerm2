//
//  iTermStatusBarSpringComponent.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 6/30/18.
//

import AppKit

// A status bar component that stretches to fill the space the other
// components leave free. In a tightly packed layout it is a “Spring” that
// pushes its neighbors apart; in a stable layout it is “Empty Space” that
// draws only a background color. Profiles save its class name in status bar
// layouts, so the runtime name must not change.
@objc(iTermStatusBarSpringComponent)
class iTermStatusBarSpringComponent: iTermStatusBarBaseComponent {
    // The knob that a tightly packed layout reads the spring constant from.
    // Profiles save it under this key.
    private static let springConstantKey = "iTermStatusBarSpringComponentSpringConstantKey"

    // The knob that a stable layout reads the spring constant from. Profiles
    // save it under this key.
    private static let sizeMultipleKey = "iTermStatusBarSpringComponentSizeMultipleKey"

    private var view: NSView?

    // Makes a spring whose only configuration is the given compression
    // resistance, with no scope. The result is always of this class, even
    // when the message is sent to a subclass.
    @objc(springComponentWithCompressionResistance:)
    class func springComponent(withCompressionResistance compressionResistance: Double) -> iTermStatusBarSpringComponent {
        let knobs: [String: Any] = [springConstantKey: NSNumber(value: compressionResistance)]
        return iTermStatusBarSpringComponent(configuration: [.knobValues: knobs], scope: nil)
    }

    // A layout algorithm value that the app does not know comes only from a
    // hand-edited profile. It is shown as in a stable layout, the algorithm a
    // layout has when it saves none.
    override func statusBarComponentExemplar(withBackgroundColor backgroundColor: NSColor,
                                             textColor: NSColor) -> Any {
        switch advancedConfiguration.layoutAlgorithm {
        case .tightlyPacked:
            return "║〜〜║"
        case .stable:
            return "       "
        @unknown default:
            return "       "
        }
    }

    override func statusBarComponentShortDescription() -> String {
        switch advancedConfiguration.layoutAlgorithm {
        case .tightlyPacked:
            return String(localized: "StatusBarSpring.ShortDescription",
                          defaultValue: "Spring",
                          comment: "Name of a status bar component that stretches like a mechanical spring to push other components apart")
        case .stable:
            fallthrough
        @unknown default:
            return String(localized: "StatusBarSpring.EmptySpaceShortDescription",
                          defaultValue: "Empty Space",
                          comment: "Name of a status bar component that fills unused space")
        }
    }

    override func statusBarComponentDetailedDescription() -> String {
        switch advancedConfiguration.layoutAlgorithm {
        case .tightlyPacked:
            return String(localized: "StatusBarSpring.DetailedDescription",
                          defaultValue: "Pushes items apart. Use one spring to right-align status bar elements that follow it. Use two to center those in between.",
                          comment: "Description of the “Spring” status bar component")
        case .stable:
            fallthrough
        @unknown default:
            return String(localized: "StatusBarSpring.EmptySpaceDetailedDescription",
                          defaultValue: "Empty space that draws only a background color.",
                          comment: "Description of the “Empty Space” status bar component")
        }
    }

    // The view is created on first use and reused afterward. Its width is
    // whatever statusBarComponentMinimumWidth() returns, which a subclass may
    // override, and its layer is filled with the spring's color.
    override func statusBarComponentView() -> NSView {
        if let view {
            return view
        }
        let newView = NSView(frame: NSRect(x: 0, y: 0, width: statusBarComponentMinimumWidth(), height: 0))
        view = newView
        newView.wantsLayer = true
        newView.layer?.backgroundColor = color()?.cgColor
        return newView
    }

    // Gives the view the requested width and its superview's height, keeping
    // its origin. A view with no superview gets a height of zero.
    override func statusBarComponentSizeView(_ view: NSView, toFitWidth width: CGFloat) {
        var rect = view.frame
        rect.size.width = width
        rect.size.height = view.superview?.frame.size.height ?? 0
        view.frame = rect
    }

    override func statusBarComponentMinimumWidth() -> CGFloat {
        return 0
    }

    // Returns the color from the component's own color knob, or, when it has
    // none, the layout's background color.
    @objc(color)
    private func color() -> NSColor? {
        let knobValues = configuration[.knobValues] as? [AnyHashable: Any]
        if let colorDictionary = knobValues?[iTermStatusBarSharedBackgroundColorKey] as? NSDictionary {
            return colorDictionary.colorValue()
        }
        return statusBarBackgroundColor
    }

    // The first knob sets the spring constant: the compression resistance in
    // a tightly packed layout, the size multiple in a stable one (also for a
    // layout algorithm value the app does not know). The second sets the
    // color.
    override func statusBarComponentKnobs() -> [iTermStatusBarComponentKnob] {
        let springConstantKnob: iTermStatusBarComponentKnob
        switch advancedConfiguration.layoutAlgorithm {
        case .tightlyPacked:
            springConstantKnob = iTermStatusBarComponentKnob(
                labelText: String(localized: "StatusBarKnob.CompressionResistance",
                                  defaultValue: "Compression Resistance:",
                                  comment: "Label for a status bar component setting: how strongly the component resists being shrunk"),
                type: .double,
                placeholder: "",
                defaultValue: NSNumber(value: 0.01),
                key: Self.springConstantKey)
        case .stable:
            fallthrough
        @unknown default:
            // The default is an integer, as profiles have always saved it.
            springConstantKnob = iTermStatusBarComponentKnob(
                labelText: String(localized: "StatusBarKnob.SizeMultiple",
                                  defaultValue: "Size Multiple:",
                                  comment: "Label for a status bar component setting: size relative to other stretchable components"),
                type: .double,
                placeholder: "",
                defaultValue: NSNumber(value: 1),
                key: Self.sizeMultipleKey)
        }
        let backgroundColorKnob = iTermStatusBarComponentKnob(
            labelText: String(localized: "StatusBarKnob.Color",
                              defaultValue: "Color",
                              comment: "Label for a status bar component setting: the component’s color"),
            type: .color,
            placeholder: nil,
            defaultValue: nil,
            key: iTermStatusBarSharedBackgroundColorKey)
        return [springConstantKnob, backgroundColorKnob]
    }

    // Returns the base class's default knob values with the compression
    // resistance set to the floating-point 0.01 and the size multiple set to
    // the integer 1.
    override class func statusBarComponentDefaultKnobs() -> [AnyHashable: Any] {
        var knobs = super.statusBarComponentDefaultKnobs()
        knobs[springConstantKey] = NSNumber(value: 0.01)
        knobs[sizeMultipleKey] = NSNumber(value: 1)
        return knobs
    }

    // Reads the knob that the layout algorithm uses: the compression
    // resistance in a tightly packed layout, the size multiple in a stable
    // one. A missing knob, or a layout algorithm value the app does not know,
    // gives 1. A string is read with NSString's doubleValue, which reads a
    // leading number and ignores what follows (“4x” gives 4) and gives 0 for
    // text that is not a number; Double(_:) would reject both. The result is
    // at least 0.01; not a number also gives 0.01.
    override func statusBarComponentSpringConstant() -> CGFloat {
        let knobValues = configuration[.knobValues] as? [AnyHashable: Any]
        let value: Any?
        switch advancedConfiguration.layoutAlgorithm {
        case .tightlyPacked:
            value = knobValues?[Self.springConstantKey]
        case .stable:
            value = knobValues?[Self.sizeMultipleKey]
        @unknown default:
            value = nil
        }
        let springConstant: Double
        switch value {
        case let number as NSNumber:
            springConstant = number.doubleValue
        case let string as NSString:
            springConstant = string.doubleValue
        default:
            springConstant = 1
        }
        // max(_:_:) returns its first argument when the second is not a
        // number.
        return max(0.01, springConstant)
    }

    override func statusBarComponentCanStretch() -> Bool {
        return true
    }

    override func statusBarComponentPreferredWidth() -> CGFloat {
        return .infinity
    }

    override func statusBarComponentHasMargins() -> Bool {
        return false
    }
}
