//
//  iTermStatusBarKnobColorViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/5/18.
//

import AppKit
import ColorPicker

// The status bar setup's control for a color knob: a label and a color well,
// loaded from iTermStatusBarKnobColorViewController.xib. The knob's value is
// a color dictionary, as -[NSColor dictionaryValue] makes it, or nil for no
// color.
@objc(iTermStatusBarKnobColorViewController)
class iTermStatusBarKnobColorViewController: NSViewController {
    @IBOutlet var label: NSTextField?

    // The xib connects the color well to the outlet named "_well", which nib
    // loading sets by key-value coding through set_well:.
    @IBOutlet @objc(_well) private var well: CPKColorWell?

    // The last value given to setValue(_:). It is shown again when the view
    // loads, because a value set before then has no well to show it in.
    private var assignedValue: NSDictionary?

    override func viewDidLoad() {
        it_betaAssert(Thread.isMainThread, "The color knob's view loads on the main thread only")
        well?.colorSpace = NSColorSpace.it_default()
        well?.noColorAllowed = true
        view.autoresizesSubviews = false
        setValue(assignedValue)
    }
}

extension iTermStatusBarKnobColorViewController: iTermStatusBarKnobViewController {
    // The well's color as a dictionary, or nil when the well shows no color
    // or the view has not loaded.
    func value() -> Any? {
        it_betaAssert(Thread.isMainThread, "The color knob's well is read on the main thread only")
        return well?.color?.dictionaryValue
    }

    // Shows the color a dictionary describes, or no color for nil. Any other
    // kind of value cannot be shown: a color knob's value is always a color
    // dictionary unless a profile was edited by hand, and the app stops
    // rather than guess at a color.
    func setValue(_ value: Any?) {
        it_betaAssert(Thread.isMainThread, "The color knob's well is set on the main thread only")
        let dictionary: NSDictionary?
        if let value {
            guard let colorDictionary = value as? NSDictionary else {
                it_fatalError("A color knob's value must be a color dictionary, not a \(type(of: value))")
            }
            dictionary = colorDictionary
        } else {
            dictionary = nil
        }
        assignedValue = dictionary
        let color = dictionary?.colorValue()
        well?.color = color
    }

    // A color knob has no placeholder, so the placeholder is ignored.
    func setDescription(_ description: String, placeholder _: String) {
        it_betaAssert(Thread.isMainThread, "The color knob's label is set on the main thread only")
        label?.stringValue = description
        sizeToFit()
    }

    // Sizes the label to its text, moves the well to keep its distance from
    // the label, and makes the view end at the well's right edge. Before the
    // view loads there are no outlets, so the distance is measured as zero;
    // reading `view` then loads the view, and its width comes from the
    // loaded well.
    func sizeToFit() {
        it_betaAssert(Thread.isMainThread, "The color knob lays out its views on the main thread only")
        let marginBetweenLabelAndWell = (well?.frame.minX ?? 0) - (label?.frame.maxX ?? 0)

        label?.sizeToFit()
        // The label's frame is set to its current value on purpose. Setting a
        // view's frame can notify the view's observers, so the assignment is
        // kept and not treated as doing nothing.
        if let label {
            let labelFrame = label.frame
            label.frame = labelFrame
        }

        var wellFrame = well?.frame ?? .zero
        wellFrame.origin.x = (label?.frame.maxX ?? 0) + marginBetweenLabelAndWell
        well?.frame = wellFrame

        var viewFrame = view.frame
        viewFrame.size.width = well?.frame.maxX ?? 0
        view.frame = viewFrame
    }

    // The well's left edge, where the setup controller lines up the controls
    // of all the knobs. It is zero before the view loads.
    func controlOffset() -> CGFloat {
        it_betaAssert(Thread.isMainThread, "The color knob's well is read on the main thread only")
        return well?.frame.minX ?? 0
    }

    // No color knob has a help link, and this control has nowhere to show one.
    func setHelp(_ url: URL) {
        it_fatalError("A color knob does not support a help URL")
    }
}
