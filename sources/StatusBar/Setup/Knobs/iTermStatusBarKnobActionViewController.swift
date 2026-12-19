//
//  iTermStatusBarKnobActionViewController.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/22/19.
//

import AppKit

// The status bar setup's control for an action knob: a button that opens the
// action editor as a sheet. When the editor ends with OK, the edited action's
// dictionary becomes the knob's value.
@objc(iTermStatusBarKnobActionViewController)
class iTermStatusBarKnobActionViewController: NSViewController {
    @objc let profileType: ProfileType

    // The knob's value, kept exactly as it was given. It is normally an
    // action dictionary (-[iTermAction dictionaryValue]) or nil, and the
    // setup controller saves whatever is here back into the component's
    // configuration.
    private var storedValue: Any?

    private var button: NSButton?

    // The editor whose sheet is open, if any.
    private var windowController: iTermEditKeyActionWindowController?

    @objc(initWithProfileType:)
    init(profileType: ProfileType) {
        self.profileType = profileType
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        it_fatalError("iTermStatusBarKnobActionViewController is not loaded from a nib")
    }

    override func loadView() {
        view = NSView()
    }

    override func viewDidLoad() {
        let button = NSButton()
        self.button = button
        button.setButtonType(.momentaryPushIn)
        button.target = self
        button.action = #selector(buttonPressed(_:))
        button.title = NSLocalizedString("StatusBarKnobAction.ConfigureAction",
                                         tableName: nil,
                                         bundle: .main,
                                         value: "Configure Action…",
                                         comment: "Button title to configure an action")
        button.bezelStyle = .texturedRounded
        button.sizeToFit()
        view.addSubview(button)
        sizeToFit()
    }

    @objc func buttonPressed(_ sender: Any?) {
        windowController?.close()
        windowController = newEditKeyActionWindowController(for: iTermAction(dictionary: savedActionDictionary()))
    }

    // Returns the dictionary to make the editor's action from. With no value,
    // an empty dictionary is used, which makes a version 0 action with an
    // empty title and parameter. Only a hand-edited profile can give a value
    // that is not a dictionary, and the app stops on one.
    private func savedActionDictionary() -> [AnyHashable: Any] {
        guard let storedValue else {
            return [:]
        }
        guard let dictionary = storedValue as? [AnyHashable: Any] else {
            it_fatalError("An action knob's value must be an action dictionary, not a \(type(of: storedValue))")
        }
        return dictionary
    }

    // Makes an editor for the action, or for a new action when the saved
    // one could not be read, and shows it as a sheet on the view's window.
    // It returns nil only if the editor could not be made.
    private func newEditKeyActionWindowController(for action: iTermAction?) -> iTermEditKeyActionWindowController? {
        guard let windowController = iTermEditKeyActionWindowController(context: .session,
                                                                        mode: .unbound,
                                                                        profileType: profileType) else {
            return nil
        }
        windowController.titleIsInterpolated = true
        // When the saved action could not be read, the editor starts from
        // each field's zero value: no escaping, the first action and the
        // current session.
        windowController.escaping = action?.escaping ?? iTermSendTextEscaping.none
        if let action {
            windowController.label = action.title
            windowController.isNewMapping = false
        } else {
            windowController.isNewMapping = true
        }
        windowController.setAction(action?.action ?? .ACTION_NEXT_SESSION,
                                   parameter: action?.parameter,
                                   applyMode: action?.applyMode ?? .currentSession)
        // Reading the editor's window loads it from its nib, which happens
        // even when this view is in no window and no sheet is shown.
        let parentWindow = view.window
        let sheet = windowController.window
        if let parentWindow, let sheet {
            parentWindow.beginSheet(sheet) { _ in
                self.editActionDidComplete()
            }
        }
        return windowController
    }

    // Keeps the edited action if the editor ended with OK, then closes the
    // editor.
    private func editActionDidComplete() {
        if windowController?.ok ?? false {
            // The dictionary is kept as one NSDictionary object, so every
            // read of the value returns that same object.
            storedValue = windowController?.unboundAction?.dictionaryValue as NSDictionary?
        }
        windowController?.window?.close()
        windowController = nil
    }
}

extension iTermStatusBarKnobActionViewController: iTermStatusBarKnobViewController {
    func value() -> Any? {
        return storedValue
    }

    func setValue(_ value: Any?) {
        storedValue = value
    }

    // The button's title does not change, so the description and the
    // placeholder are not shown.
    func setDescription(_ description: String, placeholder: String) {
    }

    // Sizes the button to its title and the view to the button. Reading
    // `view` loads the view if needed, and loading it makes the button.
    func sizeToFit() {
        button?.sizeToFit()
        var frame = view.frame
        frame.size = button?.bounds.size ?? .zero
        view.frame = frame
    }

    // The button's width less 32 points, or -32 before the view loads. The
    // setup controller lines up the knobs' controls by this offset.
    func controlOffset() -> CGFloat {
        return (button?.bounds.size.width ?? 0) - 32
    }

    // No action knob has a help link, and this control has nowhere to show
    // one.
    func setHelp(_ url: URL) {
        it_fatalError("An action knob does not support a help URL")
    }
}
