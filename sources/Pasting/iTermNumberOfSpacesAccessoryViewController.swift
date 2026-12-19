//
//  iTermNumberOfSpacesAccessoryViewController.swift
//  iTerm2
//
//  Created by George Nachman on 11/30/14.
//

import AppKit

// The accessory of the warning shown before pasting text that contains tabs.
// It is the File's Owner of NumberOfSpacesAccessoryView.xib, which holds a
// label, an editable text field and a stepper for the number of spaces each
// tab becomes. Loading the view takes the number from the setting
// kPreferenceKeyPasteWarningNumberOfSpacesPerTab, and saveToUserDefaults()
// writes it back. remoteInput() describes the field to the companion app so
// that the warning can be answered from the phone.
//
// Everything here runs on the main thread: the controller is made by the
// paste path, which shows a modal warning, and the rest is reached through
// AppKit and the warning's remote answers, which are handled on the main
// thread.
@objc(iTermNumberOfSpacesAccessoryViewController)
class iTermNumberOfSpacesAccessoryViewController: NSViewController, NSControlTextEditingDelegate {
    // The range the text field enforces as the user types; see
    // controlTextDidChange(_:).
    private static let minimum = 0
    private static let maximum = 100

    // The xib connects these by their key-value coding names, _textField and
    // _stepper. Both controls also live in the view, which the controller
    // keeps for its whole life.
    @IBOutlet @objc(_textField) var textFieldOutlet: NSTextField?
    @IBOutlet @objc(_stepper) var stepperOutlet: NSStepper?

    // The number the user chose. The text field's delegate method and the
    // stepper's action change it without going through numberOfSpaces,
    // because they have already updated the controls themselves.
    private var storedNumberOfSpaces: Int32 = 0

    // The number of spaces per tab. It is 0 until the view loads, which reads
    // the setting. Assigning it stores the value without clamping it and
    // shows it in the text field and the stepper.
    @objc var numberOfSpaces: Int32 {
        get {
            return storedNumberOfSpaces
        }
        set {
            it_betaAssert(Thread.isMainThread, "The number of spaces is set on the main thread only")
            storedNumberOfSpaces = newValue
            textFieldOutlet?.integerValue = numericCast(newValue)
            stepperOutlet?.integerValue = numericCast(newValue)
        }
    }

    // The bundle is the one that holds the receiver's class, so a subclass in
    // another bundle looks for the nib there.
    @objc init() {
        super.init(nibName: "NumberOfSpacesAccessoryView", bundle: Bundle(for: Self.self))
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    // Runs when the view's nib has loaded and connected the outlets. The
    // stored setting is shown as it is, even outside the field's range.
    override func awakeFromNib() {
        it_betaAssert(Thread.isMainThread, "The accessory's nib is loaded on the main thread only")
        numberOfSpaces = iTermPreferences.int(forKey: kPreferenceKeyPasteWarningNumberOfSpacesPerTab)
    }

    // Writes the number to the setting. Before the view has loaded the number
    // is 0, and 0 is written.
    @objc func saveToUserDefaults() {
        it_betaAssert(Thread.isMainThread, "The paste warning saves its choice on the main thread only")
        iTermPreferences.setInt(storedNumberOfSpaces, forKey: kPreferenceKeyPasteWarningNumberOfSpacesPerTab)
    }

    // The editable number field. Reading it loads the view.
    @objc var textField: NSTextField? {
        it_betaAssert(Thread.isMainThread, "The accessory's view is loaded on the main thread only")
        _ = view
        return textFieldOutlet
    }

    // Describes the number field so the companion app can show it and set it
    // when it answers the warning. Loads the view, so that the outlets and the
    // number are set. The label is the nib's own, already localized: the first
    // text field in the view that is neither the number field nor editable.
    // The getter and the setter hold the controller weakly, because the
    // warning keeps the input after the controller is gone; then the getter
    // reads 0 and the setter does nothing.
    @objc func remoteInput() -> iTermWarningRemoteInput {
        it_betaAssert(Thread.isMainThread, "The accessory's view is loaded on the main thread only")
        let label = view.subviews.lazy
            .compactMap { $0 as? NSTextField }
            .first { $0 !== self.textFieldOutlet && !$0.isEditable }?
            .stringValue
        // The identifier is not shown to the user, so it is not localized.
        return iTermWarningRemoteInput.integerInput(
            withIdentifier: "numberOfSpaces",
            label: label,
            minimum: Self.minimum,
            maximum: Self.maximum,
            getter: { [weak self] in
                return numericCast(self?.numberOfSpaces ?? 0)
            },
            setter: { [weak self] value in
                // The input calls this only with a value in minimum...maximum.
                self?.numberOfSpaces = it_narrow(value, to: Int32.self)
            })
    }

    // MARK: - Actions

    // The stepper's action, connected in the xib. Shows the stepper's value in
    // the text field and keeps what the field then holds.
    @IBAction func stepperDidChange(_ sender: Any?) {
        it_betaAssert(Thread.isMainThread, "The stepper's action runs on the main thread only")
        // Only the nib's stepper sends this action. A nil sender reads as 0.
        textFieldOutlet?.integerValue = (sender as? NSControl)?.integerValue ?? 0
        storedNumberOfSpaces = it_narrow(textFieldOutlet?.integerValue ?? 0, to: Int32.self)
    }

    // MARK: - NSControlTextEditingDelegate

    // The text field's delegate method, connected in the xib. Clamps what was
    // typed to minimum...maximum (text that is not a number reads as 0), puts
    // the result back in the field and the stepper, and keeps it.
    func controlTextDidChange(_ obj: Notification) {
        it_betaAssert(Thread.isMainThread, "The text field reports typing on the main thread only")
        let typed = textFieldOutlet?.integerValue ?? 0
        let clamped = max(Self.minimum, min(Self.maximum, typed))
        textFieldOutlet?.integerValue = clamped
        stepperOutlet?.integerValue = textFieldOutlet?.integerValue ?? 0
        storedNumberOfSpaces = it_narrow(textFieldOutlet?.integerValue ?? 0, to: Int32.self)
    }
}
