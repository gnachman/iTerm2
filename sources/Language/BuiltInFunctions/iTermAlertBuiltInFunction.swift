//
//  iTermAlertBuiltInFunction.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 2/28/19.
//

import AppKit

// iterm2.alert(title:subtitle:buttons:window_id:) shows an alert with the given buttons and gives
// the response code of the button the user clicked: 1000 for the first, 1001 for the second, and
// so on. With the ID of a window it is a sheet on that window; otherwise it is app-modal.
@objc(iTermAlertBuiltInFunction)
class iTermAlertBuiltInFunction: NSObject, iTermBuiltInFunctionProtocol {
    @objc(registerBuiltInFunction)
    class func register() {
        let title = "title"
        let subtitle = "subtitle"
        let buttons = "buttons"
        let windowID = "window_id"

        let function = iTermBuiltInFunction(name: "alert",
                                            arguments: [title: NSString.self,
                                                        subtitle: NSString.self,
                                                        buttons: NSArray.self,
                                                        windowID: NSObject.self],
                                            optionalArguments: [windowID],
                                            defaultValues: [windowID: ""],
                                            context: [],
                                            // Localization unneeded
                                            sideEffectsPlaceholder: "[alert]") { parameters, completion in
            // The registry calls this block only with every required argument present and of the
            // class declared above.
            self.showAlert(title: parameters[title] as? String ?? "",
                           subtitle: parameters[subtitle] as? String ?? "",
                           buttons: parameters[buttons] as? [Any] ?? [],
                           windowID: parameters[windowID] as? String,
                           completion: completion)
        }
        iTermBuiltInFunctions.sharedInstance().register(function, namespace: "iterm2")
    }

    @objc(showAlertWithTitle:subtitle:buttons:windowID:completion:)
    class func showAlert(title: String,
                         subtitle: String,
                         buttons: [Any],
                         windowID: String?,
                         completion: @escaping iTermBuiltInFunctionCompletionBlock) {
        it_betaAssert(Thread.isMainThread, "iterm2.alert shows an NSAlert, which AppKit allows only on the main thread")
        let alert = self.alert(title: title, subtitle: subtitle, buttons: buttons)
        if let window = iTermController.sharedInstance()?.terminal(withGuid: windowID)?.window {
            completion(alert.runSheetModal(for: window).rawValue, nil)
        } else {
            completion(alert.runModal().rawValue, nil)
        }
    }

    // Makes the alert, with one button for each element of `buttons` that is a string, in order.
    // Elements of any other class are skipped.
    @objc(alertWithTitle:subtitle:buttons:)
    class func alert(title: String, subtitle: String, buttons: [Any]) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = subtitle
        for case let text as String in buttons {
            alert.addButton(withTitle: text)
        }
        return alert
    }
}

// iterm2.get_string(title:subtitle:placeholder:defaultValue:window_id:) asks the user to enter a
// string in a text field and gives what the field holds when the user clicks OK.
@objc(iTermGetStringBuiltInFunction)
class iTermGetStringBuiltInFunction: NSObject, iTermBuiltInFunctionProtocol {
    @objc(registerBuiltInFunction)
    class func register() {
        let title = "title"
        let subtitle = "subtitle"
        let placeholder = "placeholder"
        let defaultValue = "defaultValue"
        let windowID = "window_id"
        let function = iTermBuiltInFunction(name: "get_string",
                                            arguments: [title: NSString.self,
                                                        subtitle: NSString.self,
                                                        placeholder: NSString.self,
                                                        defaultValue: NSString.self,
                                                        windowID: NSObject.self],
                                            optionalArguments: [windowID],
                                            defaultValues: [:],
                                            context: [],
                                            // Localization unneeded
                                            sideEffectsPlaceholder: "[get_string]") { parameters, completion in
            // The registry calls this block only with every required argument present and of the
            // class declared above.
            self.showAlertWithTextFieldAccessory(title: parameters[title] as? String ?? "",
                                                 subtitle: parameters[subtitle] as? String ?? "",
                                                 placeholder: parameters[placeholder] as? String ?? "",
                                                 defaultValue: parameters[defaultValue] as? String ?? "",
                                                 windowID: parameters[windowID] as? String,
                                                 completion: completion)
        }
        iTermBuiltInFunctions.sharedInstance().register(function, namespace: "iterm2")
    }

    @objc(showAlertWithTextFieldAccessoryWithTitle:subtitle:placeholder:defaultValue:windowID:completion:)
    class func showAlertWithTextFieldAccessory(title: String,
                                               subtitle: String,
                                               placeholder: String,
                                               defaultValue: String,
                                               windowID: String?,
                                               completion: @escaping iTermBuiltInFunctionCompletionBlock) {
        it_betaAssert(Thread.isMainThread, "iterm2.get_string shows a warning with a text field, which AppKit allows only on the main thread")
        let textField = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        textField.isEditable = true
        textField.isSelectable = true
        textField.stringValue = defaultValue
        textField.placeholderString = placeholder

        let warning = self.warning(title: title, subtitle: subtitle, textField: textField, windowID: windowID)
        warning.runModalAsync { _, _ in
            completion(textField.stringValue, nil)
        }
    }

    // Makes the warning that shows `textField` below the text, with a single OK button. The iTerm2
    // Buddy app on a paired phone can fill in the field too.
    @objc(warningWithTitle:subtitle:textField:windowID:)
    class func warning(title: String,
                       subtitle: String,
                       textField: NSTextField,
                       windowID: String?) -> iTermWarning {
        let warning = iTermWarning()
        warning.heading = title
        warning.title = subtitle
        warning.actionLabels = [iTermLocalizedOK()]
        warning.warningType = .kiTermWarningTypePersistent
        warning.accessory = textField
        // Localization unneeded
        warning.remoteInputs = [.textInput(withIdentifier: "string", label: nil, textField: textField)]
        warning.initialFirstResponder = textField
        // With a window this is a sheet that does not block. Without one it is app-modal.
        warning.window = iTermController.sharedInstance()?.terminal(withGuid: windowID)?.window
        return warning
    }
}

// The controls of a poly-modal alert that iTermGetPolyModalAlertBuiltInFunction reads once the
// alert is dismissed, to describe what the user chose.
@objc(iTermPolyModalItems)
class iTermPolyModalItems: NSObject {
    // The button titles as the caller gave them, which may include elements that are not strings
    // and so have no button. The result names the element at the index of the clicked button.
    @objc var buttons: [Any]?
    @objc var checkboxes: [NSButton]?
    @objc var comboBox: NSComboBox?
    @objc var textField: NSTextField?
}

// iterm2.get_poly_modal_alert(...) shows an alert with buttons and, below its text, a stack of an
// optional combo box, checkboxes and an optional text field. It gives a dictionary saying which
// button was clicked ("button"), which checkboxes are checked ("checks"), what the combo box
// shows ("combo") and what the text field holds ("tf_text").
@objc(iTermGetPolyModalAlertBuiltInFunction)
class iTermGetPolyModalAlertBuiltInFunction: NSObject, iTermBuiltInFunctionProtocol {
    @objc(polyModalCompletion:tag:)
    class func polyModalCompletion(_ polyModalItems: iTermPolyModalItems,
                                   tag: NSApplication.ModalResponse) -> NSDictionary {
        // An NSMutableDictionary, because the order of its keys, which scripts see, is the same on
        // every launch. A Swift dictionary's key order changes from one launch to the next.
        let result = NSMutableDictionary()

        let index = tag.rawValue - 1000
        if let buttons = polyModalItems.buttons, index >= 0, index < buttons.count {
            result["button"] = buttons[index]
        }

        if let textField = polyModalItems.textField {
            result["tf_text"] = textField.stringValue
        }

        if let checkboxes = polyModalItems.checkboxes {
            result["checks"] = checkboxes.compactMap { $0.state == .on ? $0.title : nil }
        }

        if let comboBox = polyModalItems.comboBox {
            let comboBoxIndex = comboBox.indexOfSelectedItem
            if comboBoxIndex >= 0 {
                result["combo"] = comboBox.itemObjectValue(at: comboBoxIndex)
            } else {
                result["combo"] = ""
            }
        }

        return result
    }

    // The frame of the accessory stack: 30 points for a text field (made only when there are a
    // placeholder and a default value), 30 for a combo box and 25 for each checkbox, as wide as
    // the integer value of `alertWidth`.
    @objc(stackRectangle:comboboxItems:checkboxes:textFieldParams:alertWidth:)
    class func stackRectangle(_ buttons: [Any],
                              comboboxItems: [Any],
                              checkboxes: [Any],
                              textFieldParams: [Any],
                              alertWidth: NSNumber) -> NSRect {
        var height: CGFloat = 0
        if textFieldParams.count >= 2 {
            height += 30
        }
        if !comboboxItems.isEmpty {
            height += 30
        }
        height += CGFloat(checkboxes.count) * 25

        return NSRect(x: 0, y: 0, width: CGFloat(alertWidth.intValue), height: height)
    }

    @objc(registerBuiltInFunction)
    class func register() {
        let title = "title"
        let subtitle = "subtitle"
        let buttons = "buttons"
        let checkboxes = "checkboxes"
        let checkboxDefaults = "checkboxDefaults"
        let comboboxItems = "comboboxItems"
        let comboboxDefault = "comboboxDefault"
        let textFieldParams = "textFieldParams"
        let alertWidth = "width"
        let windowID = "window_id"

        let function = iTermBuiltInFunction(name: "get_poly_modal_alert",
                                            arguments: [title: NSString.self,
                                                        subtitle: NSString.self,
                                                        buttons: NSArray.self,
                                                        checkboxes: NSArray.self,
                                                        checkboxDefaults: NSArray.self,
                                                        comboboxItems: NSArray.self,
                                                        comboboxDefault: NSString.self,
                                                        textFieldParams: NSArray.self,
                                                        alertWidth: NSNumber.self,
                                                        windowID: NSObject.self],
                                            optionalArguments: [windowID],
                                            defaultValues: [windowID: ""],
                                            context: [],
                                            // Localization unneeded
                                            sideEffectsPlaceholder: "[get_poly_modal_alert]") { parameters, completion in
            // The registry calls this block only with every required argument present and of the
            // class declared above.
            self.showPolyModalAlert(parameters[title] as? String ?? "",
                                    subtitle: parameters[subtitle] as? String ?? "",
                                    buttons: parameters[buttons] as? [Any] ?? [],
                                    checkboxes: parameters[checkboxes] as? [Any] ?? [],
                                    checkboxDefaults: parameters[checkboxDefaults] as? [Any] ?? [],
                                    comboboxItems: parameters[comboboxItems] as? [Any] ?? [],
                                    comboboxDefault: parameters[comboboxDefault] as? String ?? "",
                                    textFieldParams: parameters[textFieldParams] as? [Any] ?? [],
                                    alertWidth: parameters[alertWidth] as? NSNumber ?? 0,
                                    windowID: parameters[windowID] as? String,
                                    completion: completion)
        }
        iTermBuiltInFunctions.sharedInstance().register(function, namespace: "iterm2")
    }

    @objc(showPolyModalAlert:subtitle:buttons:checkboxes:checkboxDefaults:comboboxItems:comboboxDefault:textFieldParams:alertWidth:windowID:completion:)
    class func showPolyModalAlert(_ title: String,
                                  subtitle: String,
                                  buttons: [Any],
                                  checkboxes: [Any],
                                  checkboxDefaults: [Any],
                                  comboboxItems: [Any],
                                  comboboxDefault: String,
                                  textFieldParams: [Any],
                                  alertWidth: NSNumber,
                                  windowID: String?,
                                  completion: @escaping iTermBuiltInFunctionCompletionBlock) {
        it_betaAssert(Thread.isMainThread, "iterm2.get_poly_modal_alert shows an NSAlert, which AppKit allows only on the main thread")
        // A script can put any JSON value in the arrays, so elements that the controls cannot use
        // fail the call here, before anything is built or shown.
        if let error = inputError(checkboxes: checkboxes,
                                  checkboxDefaults: checkboxDefaults,
                                  comboboxItems: comboboxItems) {
            completion(nil, error)
            return
        }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = subtitle
        let polyModalItems = iTermPolyModalItems()
        polyModalItems.buttons = buttons
        for case let buttonTitle as String in buttons {
            alert.addButton(withTitle: buttonTitle)
        }
        let stackViews = NSMutableArray()
        addComboBox(items: comboboxItems,
                    defaultItem: comboboxDefault,
                    stackViews: stackViews,
                    polyModalItems: polyModalItems)
        addAccessory(to: alert,
                     buttons: buttons,
                     checkboxes: checkboxes,
                     checkboxDefaults: checkboxDefaults,
                     comboboxItems: comboboxItems,
                     textFieldParams: textFieldParams,
                     alertWidth: alertWidth,
                     stackViews: stackViews,
                     polyModalItems: polyModalItems)
        let responseTag: NSApplication.ModalResponse
        if let window = iTermController.sharedInstance()?.terminal(withGuid: windowID)?.window {
            responseTag = alert.runSheetModal(for: window)
        } else {
            responseTag = alert.runModal()
        }
        completion(polyModalCompletion(polyModalItems, tag: responseTag), nil)
    }

    // The error for arguments that cannot make a poly-modal alert, or nil when they can. Code 1:
    // the checkboxes and their defaults differ in number. Code 2: a combo box item is not a
    // string. Code 3: a checkbox default is neither a number nor a string.
    private class func inputError(checkboxes: [Any],
                                  checkboxDefaults: [Any],
                                  comboboxItems: [Any]) -> NSError? {
        let code: Int
        let errorMessage: String
        if !comboboxItems.allSatisfy({ $0 is NSString }) {
            code = 2
            errorMessage = String(localized: "PolyModalAlert.ComboBoxItemNotString",
                                  defaultValue: "Every combo box item must be a string",
                                  comment: "Error when a script gives a poly-modal alert a combo box item that is not a string, such as a number")
        } else if checkboxes.count != checkboxDefaults.count {
            code = 1
            errorMessage = String(localized: "PolyModalAlert.CheckboxDefaultsMismatch",
                                  defaultValue: "Number of checkboxes does not match number of defaults",
                                  comment: "Error when the checkboxes and checkboxDefaults arrays have different lengths")
        } else if !checkboxDefaults.allSatisfy({ integerValue(of: $0) != nil }) {
            code = 3
            errorMessage = String(localized: "PolyModalAlert.CheckboxDefaultNotNumber",
                                  defaultValue: "Every checkbox default must be a number",
                                  comment: "Error when a script gives a poly-modal alert a checkbox default that is not a number, such as None or a list")
        } else {
            return nil
        }
        return NSError(domain: "iTermPolyModalAlertError",
                       code: code,
                       userInfo: [NSLocalizedDescriptionKey: errorMessage])
    }

    // Adds a combo box holding `comboboxItems` to `stackViews`, with `comboboxDefault` selected if
    // it is among them. Does nothing when there are no items. Every item must be a string, which
    // showPolyModalAlert checks before it calls this.
    @objc(addComboBoxWithItems:defaultItem:stackViews:polyModalItems:)
    class func addComboBox(items comboboxItems: [Any],
                           defaultItem comboboxDefault: String,
                           stackViews: NSMutableArray,
                           polyModalItems: iTermPolyModalItems) {
        guard !comboboxItems.isEmpty else {
            return
        }
        let comboBox = NSComboBox()
        for item in comboboxItems {
            comboBox.addItem(withObjectValue: item)
            guard let itemString = item as? NSString else {
                it_fatalError("A combo box item of get_poly_modal_alert is a \(type(of: item)), not a string")
            }
            // Compared as NSString, which compares UTF-16 code units: Swift's == on String would
            // also match a differently composed form of the same accented text.
            if itemString.isEqual(to: comboboxDefault) {
                comboBox.selectItem(withObjectValue: item)
            }
        }
        stackViews.add(comboBox)
        polyModalItems.comboBox = comboBox
    }

    // Puts the checkboxes and the text field below whatever `stackViews` already holds, makes a
    // vertical stack of them the alert's accessory view, and gives the text field the keyboard
    // focus.
    @objc(addAccessoryToAlert:buttons:checkboxes:checkboxDefaults:comboboxItems:textFieldParams:alertWidth:stackViews:polyModalItems:)
    class func addAccessory(to alert: NSAlert,
                            buttons: [Any],
                            checkboxes: [Any],
                            checkboxDefaults: [Any],
                            comboboxItems: [Any],
                            textFieldParams: [Any],
                            alertWidth: NSNumber,
                            stackViews: NSMutableArray,
                            polyModalItems: iTermPolyModalItems) {
        if !checkboxes.isEmpty {
            var checkboxViews = [NSButton]()
            for (index, checkboxTitle) in checkboxes.enumerated() {
                let currentCheckbox = NSButton(frame: .zero)
                currentCheckbox.translatesAutoresizingMaskIntoConstraints = true
                currentCheckbox.setButtonType(.switch)
                // An NSButton given a title that is not a string shows an empty title, so such an
                // element gets the empty string.
                currentCheckbox.title = checkboxTitle as? String ?? ""
                // showPolyModalAlert checks that every default has an integer value before it
                // calls this.
                guard let defaultState = integerValue(of: checkboxDefaults[index]) else {
                    it_fatalError("A checkbox default of get_poly_modal_alert is a \(type(of: checkboxDefaults[index])), which has no integer value")
                }
                currentCheckbox.state = NSControl.StateValue(rawValue: defaultState)
                checkboxViews.append(currentCheckbox)
                stackViews.add(currentCheckbox)
            }
            polyModalItems.checkboxes = checkboxViews
        }

        if textFieldParams.count >= 2 {
            let textField = NSTextField(frame: .zero)
            textField.isEditable = true
            textField.isSelectable = true
            // The default value may be any element a script put in the array. Setting it as the
            // object value shows a string as it is and anything else as the text field formats
            // it, for example a number 7 as “7” and a null as “<null>”.
            textField.objectValue = textFieldParams[1]
            // A placeholder that is not a string shows no placeholder.
            textField.placeholderString = textFieldParams[0] as? String
            stackViews.add(textField)
            polyModalItems.textField = textField
        }
        // Every element of stackViews is a view made by this class.
        let stackView = NSStackView(views: stackViews.compactMap { $0 as? NSView })
        stackView.orientation = .vertical
        stackView.alignment = .left
        stackView.distribution = .fill
        stackView.clipsToBounds = true
        stackView.frame = stackRectangle(buttons,
                                         comboboxItems: comboboxItems,
                                         checkboxes: checkboxes,
                                         textFieldParams: textFieldParams,
                                         alertWidth: alertWidth)
        stackView.translatesAutoresizingMaskIntoConstraints = true
        alert.accessoryView = stackView
        alert.layout()
        if let textField = polyModalItems.textField {
            alert.window.makeFirstResponder(textField)
        }
    }

    // The integer value of a checkbox default: a number, or a string holding one. Anything else,
    // such as a null, a list or a dictionary, has no integer value and gives nil. NSString's
    // integerValue reads a leading number and ignores what follows, and gives 0 for a string that
    // does not start with one; Int(String) would give nil for such a string.
    private class func integerValue(of checkboxDefault: Any) -> Int? {
        switch checkboxDefault {
        case let number as NSNumber:
            return number.intValue
        case let string as NSString:
            return string.integerValue
        default:
            return nil
        }
    }
}
