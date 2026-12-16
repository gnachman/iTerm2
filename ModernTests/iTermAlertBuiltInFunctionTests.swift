//
//  iTermAlertBuiltInFunctionTests.swift
//  ModernTests
//
//  Tests of the three built-in functions that ask the user something in an
//  alert: iterm2.alert(title:subtitle:buttons:window_id:), which shows
//  buttons and gives the response code of the one clicked;
//  iterm2.get_string(title:subtitle:placeholder:defaultValue:window_id:),
//  which gives what the user typed in a text field; and
//  iterm2.get_poly_modal_alert(...), which shows buttons, checkboxes, a
//  combo box and a text field and gives a dictionary describing what the
//  user chose. The classes are found by their runtime names and their class
//  methods are sent by selector, as the registry reaches them. Running an
//  alert's modal loop needs a person, so the tests build each alert with
//  the methods that construct it and inspect the result, and answer the
//  get_string warning through iTermWarning's test handler. Each test
//  replaces the shared registry's functions and restores them afterwards.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The class methods of the three function classes that the tests send by
// selector through AnyObject.
@objc private protocol AlertBuiltInFunctionSelectors {
    @objc(registerBuiltInFunction)
    func testRegister()

    @objc(alertWithTitle:subtitle:buttons:)
    func testAlert(title: String, subtitle: String, buttons: [Any]) -> NSAlert

    @objc(warningWithTitle:subtitle:textField:windowID:)
    func testWarning(title: String, subtitle: String, textField: NSTextField, windowID: String?) -> iTermWarning

    @objc(polyModalCompletion:tag:)
    func testPolyModalCompletion(_ items: NSObject, tag: Int) -> NSDictionary

    @objc(stackRectangle:comboboxItems:checkboxes:textFieldParams:alertWidth:)
    func testStackRectangle(_ buttons: [Any],
                            comboboxItems: [Any],
                            checkboxes: [Any],
                            textFieldParams: [Any],
                            alertWidth: NSNumber) -> NSRect

    @objc(addComboBoxWithItems:defaultItem:stackViews:polyModalItems:)
    func testAddComboBox(items: [Any], defaultItem: String?, stackViews: NSMutableArray, polyModalItems: NSObject)

    @objc(addAccessoryToAlert:buttons:checkboxes:checkboxDefaults:comboboxItems:textFieldParams:alertWidth:stackViews:polyModalItems:)
    func testAddAccessory(to alert: NSAlert,
                          buttons: [Any],
                          checkboxes: [Any],
                          checkboxDefaults: [Any],
                          comboboxItems: [Any],
                          textFieldParams: [Any],
                          alertWidth: NSNumber,
                          stackViews: NSMutableArray,
                          polyModalItems: NSObject)
}

final class iTermAlertBuiltInFunctionTests: XCTestCase {
    private var savedRegistry: Any?
    private var savedWarningHandler: iTermWarningHandler?

    override func setUp() {
        super.setUp()
        savedRegistry = iTermBuiltInFunctions.sharedInstance().savedState()
        iTermBuiltInFunctions.sharedInstance().restoreState(NSMutableDictionary())
        savedWarningHandler = iTermWarning.warningHandler()
    }

    override func tearDown() {
        iTermWarning.setWarningHandler(savedWarningHandler)
        if let savedRegistry {
            iTermBuiltInFunctions.sharedInstance().restoreState(savedRegistry)
        }
        super.tearDown()
    }

    // MARK: - Helpers

    private func functionClass(_ name: String) throws -> AnyObject {
        let cls = try XCTUnwrap(NSClassFromString(name), "no class \(name)")
        return cls as AnyObject
    }

    private var alertClass: AnyObject { get throws { try functionClass("iTermAlertBuiltInFunction") } }
    private var getStringClass: AnyObject { get throws { try functionClass("iTermGetStringBuiltInFunction") } }
    private var polyClass: AnyObject { get throws { try functionClass("iTermGetPolyModalAlertBuiltInFunction") } }

    private func register(_ cls: AnyObject) {
        cls.testRegister?()
    }

    // The functions registered under a qualified name, read from the registry's saved state.
    private func registeredFunctions(_ qualifiedName: String) -> [iTermBuiltInFunction] {
        let state = iTermBuiltInFunctions.sharedInstance().savedState() as? NSDictionary
        return (state?[qualifiedName] as? [iTermBuiltInFunction]) ?? []
    }

    private func makePolyModalItems() throws -> NSObject {
        let cls = try XCTUnwrap(NSClassFromString("iTermPolyModalItems") as? NSObject.Type)
        return cls.init()
    }

    private func checkbox(_ title: String, state: NSControl.StateValue) -> NSButton {
        let button = NSButton(frame: .zero)
        button.setButtonType(.switch)
        button.title = title
        // Without this a switch turns the mixed state into on.
        button.allowsMixedState = (state == .mixed)
        button.state = state
        return button
    }

    private struct Outcome {
        var called = 0
        var result: Any?
        var error: Error?
    }

    // Calls a registered function's block directly with these parameters.
    private func callBlock(_ qualifiedName: String, _ parameters: [String: Any]) throws -> Outcome {
        let function = try XCTUnwrap(registeredFunctions(qualifiedName).first)
        var outcome = Outcome()
        function.block(parameters) { result, error in
            outcome.called += 1
            outcome.result = result
            outcome.error = error
        }
        return outcome
    }

    private func callWithoutSideEffects(_ name: String, _ parameters: [String: Any]) -> Outcome {
        var outcome = Outcome()
        iTermBuiltInFunctions.sharedInstance().callFunction(withName: name,
                                                            namespace: "iterm2",
                                                            parameters: parameters,
                                                            scope: iTermVariableScope(),
                                                            sideEffectsAllowed: false) { result, error in
            outcome.called += 1
            outcome.result = result
            outcome.error = error
        }
        return outcome
    }

    private final class WarningAnswerer: NSObject, iTermWarningHandler {
        var alerts = [NSAlert]()
        var typedText: String?
        var textFieldSeen: NSTextField?

        func warningWouldShow(_ alert: NSAlert, identifier: String?) -> NSApplication.ModalResponse {
            alerts.append(alert)
            if let textField = Self.firstEditableTextField(alert.accessoryView) {
                textFieldSeen = textField
                if let typedText {
                    textField.stringValue = typedText
                }
            }
            return .alertFirstButtonReturn
        }

        // The first editable text field in a view's tree, searched depth first.
        static func firstEditableTextField(_ view: NSView?) -> NSTextField? {
            guard let view else {
                return nil
            }
            if let textField = view as? NSTextField, textField.isEditable {
                return textField
            }
            for subview in view.subviews {
                if let found = firstEditableTextField(subview) {
                    return found
                }
            }
            return nil
        }
    }

    // MARK: - Classes

    func testClassesAndProtocol() throws {
        let proto = try XCTUnwrap(NSProtocolFromString("iTermBuiltInFunction"))
        for name in ["iTermAlertBuiltInFunction", "iTermGetStringBuiltInFunction", "iTermGetPolyModalAlertBuiltInFunction"] {
            let cls: AnyClass = try XCTUnwrap(NSClassFromString(name), name)
            XCTAssertTrue(class_getSuperclass(cls) === NSObject.self, name)
            XCTAssertTrue(class_conformsToProtocol(cls, proto), name)
        }
        let items: AnyClass = try XCTUnwrap(NSClassFromString("iTermPolyModalItems"))
        XCTAssertTrue(class_getSuperclass(items) === NSObject.self)
    }

    // MARK: - iterm2.alert

    func testAlertRegistration() throws {
        register(try alertClass)
        let functions = registeredFunctions("iterm2.alert")
        XCTAssertEqual(functions.count, 1)
        let function = try XCTUnwrap(functions.first)
        XCTAssertEqual(function.name, "alert")
        XCTAssertEqual(Set(function.argumentsAndTypes.keys), ["title", "subtitle", "buttons", "window_id"])
        XCTAssertTrue(function.argumentsAndTypes["title"] == NSString.self)
        XCTAssertTrue(function.argumentsAndTypes["subtitle"] == NSString.self)
        XCTAssertTrue(function.argumentsAndTypes["buttons"] == NSArray.self)
        XCTAssertTrue(function.argumentsAndTypes["window_id"] == NSObject.self)
        XCTAssertEqual(function.optionalArguments, ["window_id"])
        XCTAssertEqual(function.defaultValues, ["window_id": ""])
        XCTAssertEqual(function.sideEffectsPlaceholder, "[alert]")
        XCTAssertEqual(iTermBuiltInFunctions.sharedInstance().registeredFunctionSignatureDictionary().keys.sorted(),
                       ["iterm2.alert"])
    }

    func testAlertWithoutSideEffectsGivesThePlaceholder() throws {
        register(try alertClass)
        let outcome = callWithoutSideEffects("alert", ["title": "T", "subtitle": "S", "buttons": ["OK"], "window_id": NSNull()])
        XCTAssertEqual(outcome.called, 1)
        XCTAssertEqual(outcome.result as? String, "[alert]")
        XCTAssertNil(outcome.error)
    }

    // Each button that is a string becomes a button of the alert, in order; anything else is
    // skipped.
    func testAlertConstruction() throws {
        let alert = try XCTUnwrap(try alertClass.testAlert?(title: "The title",
                                                            subtitle: "The subtitle",
                                                            buttons: ["First", 3, "Second", NSNull(), "Third"]))
        XCTAssertEqual(alert.messageText, "The title")
        XCTAssertEqual(alert.informativeText, "The subtitle")
        XCTAssertEqual(alert.buttons.map(\.title), ["First", "Second", "Third"])
        XCTAssertNil(alert.accessoryView)
    }

    // MARK: - iterm2.get_string

    func testGetStringRegistration() throws {
        register(try getStringClass)
        let functions = registeredFunctions("iterm2.get_string")
        XCTAssertEqual(functions.count, 1)
        let function = try XCTUnwrap(functions.first)
        XCTAssertEqual(function.name, "get_string")
        XCTAssertEqual(Set(function.argumentsAndTypes.keys),
                       ["title", "subtitle", "placeholder", "defaultValue", "window_id"])
        for name in ["title", "subtitle", "placeholder", "defaultValue"] {
            XCTAssertTrue(function.argumentsAndTypes[name] == NSString.self, name)
        }
        XCTAssertTrue(function.argumentsAndTypes["window_id"] == NSObject.self)
        XCTAssertEqual(function.optionalArguments, ["window_id"])
        XCTAssertEqual(function.defaultValues, [:])
        XCTAssertEqual(function.sideEffectsPlaceholder, "[get_string]")
        XCTAssertEqual(iTermBuiltInFunctions.sharedInstance().registeredFunctionSignatureDictionary().keys.sorted(),
                       ["iterm2.get_string"])
    }

    func testGetStringWithoutSideEffectsGivesThePlaceholder() throws {
        register(try getStringClass)
        let outcome = callWithoutSideEffects("get_string", ["title": "T",
                                                            "subtitle": "S",
                                                            "placeholder": "P",
                                                            "defaultValue": "D",
                                                            "window_id": NSNull()])
        XCTAssertEqual(outcome.called, 1)
        XCTAssertEqual(outcome.result as? String, "[get_string]")
        XCTAssertNil(outcome.error)
    }

    func testGetStringWarningConstruction() throws {
        let textField = NSTextField(frame: .zero)
        textField.stringValue = "current"
        let warning = try XCTUnwrap(try getStringClass.testWarning?(title: "Heading text",
                                                                    subtitle: "Body text",
                                                                    textField: textField,
                                                                    windowID: "no-such-window"))
        XCTAssertEqual(warning.heading, "Heading text")
        XCTAssertEqual(warning.title, "Body text")
        XCTAssertEqual(warning.actionLabels, [iTermLocalizedOK()])
        XCTAssertEqual(warning.warningType, .kiTermWarningTypePersistent)
        XCTAssertTrue(warning.accessory === textField)
        XCTAssertTrue(warning.initialFirstResponder === textField)
        XCTAssertNil(warning.window)
        let inputs = try XCTUnwrap(warning.remoteInputs)
        XCTAssertEqual(inputs.count, 1)
        let input = try XCTUnwrap(inputs.first)
        XCTAssertEqual(input.identifier, "string")
        XCTAssertNil(input.label)
        XCTAssertFalse(input.isInteger)
        XCTAssertFalse(input.isSecret)
        XCTAssertEqual(input.currentValue(), "current")
        input.applyValue("from the phone")
        XCTAssertEqual(textField.stringValue, "from the phone")
    }

    // The whole call, answered by the warning handler: the text field starts with the default
    // value and the placeholder, and the function gives what the field holds when the alert is
    // answered.
    func testGetStringGivesWhatWasTyped() throws {
        register(try getStringClass)
        let answerer = WarningAnswerer()
        answerer.typedText = "typed by the user"
        iTermWarning.setWarningHandler(answerer)
        let outcome = try callBlock("iterm2.get_string", ["title": "Heading",
                                                          "subtitle": "Body",
                                                          "placeholder": "Placeholder",
                                                          "defaultValue": "Default"])
        XCTAssertEqual(answerer.alerts.count, 1)
        let alert = try XCTUnwrap(answerer.alerts.first)
        XCTAssertEqual(alert.messageText, "Heading")
        XCTAssertEqual(alert.informativeText, "Body")
        XCTAssertEqual(alert.buttons.map(\.title), [iTermLocalizedOK()])
        let textField = try XCTUnwrap(answerer.textFieldSeen)
        XCTAssertEqual(textField.placeholderString, "Placeholder")
        XCTAssertTrue(textField.isEditable)
        XCTAssertTrue(textField.isSelectable)
        XCTAssertEqual(textField.frame.size, NSSize(width: 200, height: 24))
        XCTAssertEqual(outcome.called, 1)
        XCTAssertEqual(outcome.result as? String, "typed by the user")
        XCTAssertNil(outcome.error)
    }

    func testGetStringGivesTheDefaultWhenNothingWasTyped() throws {
        register(try getStringClass)
        let answerer = WarningAnswerer()
        iTermWarning.setWarningHandler(answerer)
        let outcome = try callBlock("iterm2.get_string", ["title": "Heading",
                                                          "subtitle": "Body",
                                                          "placeholder": "Placeholder",
                                                          "defaultValue": "Default"])
        XCTAssertEqual(answerer.textFieldSeen?.stringValue, "Default")
        XCTAssertEqual(outcome.called, 1)
        XCTAssertEqual(outcome.result as? String, "Default")
        XCTAssertNil(outcome.error)
    }

    // MARK: - iterm2.get_poly_modal_alert

    func testPolyModalRegistration() throws {
        register(try polyClass)
        let functions = registeredFunctions("iterm2.get_poly_modal_alert")
        XCTAssertEqual(functions.count, 1)
        let function = try XCTUnwrap(functions.first)
        XCTAssertEqual(function.name, "get_poly_modal_alert")
        let expected: [String: AnyClass] = ["title": NSString.self,
                                            "subtitle": NSString.self,
                                            "buttons": NSArray.self,
                                            "checkboxes": NSArray.self,
                                            "checkboxDefaults": NSArray.self,
                                            "comboboxItems": NSArray.self,
                                            "comboboxDefault": NSString.self,
                                            "textFieldParams": NSArray.self,
                                            "width": NSNumber.self,
                                            "window_id": NSObject.self]
        XCTAssertEqual(Set(function.argumentsAndTypes.keys), Set(expected.keys))
        for (name, type) in expected {
            XCTAssertTrue(function.argumentsAndTypes[name] == type, name)
        }
        XCTAssertEqual(function.optionalArguments, ["window_id"])
        XCTAssertEqual(function.defaultValues, ["window_id": ""])
        XCTAssertEqual(function.sideEffectsPlaceholder, "[get_poly_modal_alert]")
        XCTAssertEqual(iTermBuiltInFunctions.sharedInstance().registeredFunctionSignatureDictionary().keys.sorted(),
                       ["iterm2.get_poly_modal_alert"])
    }

    private func polyParameters(checkboxes: [Any] = [], checkboxDefaults: [Any] = []) -> [String: Any] {
        return ["title": "T",
                "subtitle": "S",
                "buttons": ["OK"],
                "checkboxes": checkboxes,
                "checkboxDefaults": checkboxDefaults,
                "comboboxItems": ["a", "b"],
                "comboboxDefault": "b",
                "textFieldParams": ["placeholder", "default"],
                "width": 300]
    }

    func testPolyModalWithoutSideEffectsGivesThePlaceholder() throws {
        register(try polyClass)
        var parameters = polyParameters()
        parameters["window_id"] = NSNull()
        let outcome = callWithoutSideEffects("get_poly_modal_alert", parameters)
        XCTAssertEqual(outcome.called, 1)
        XCTAssertEqual(outcome.result as? String, "[get_poly_modal_alert]")
        XCTAssertNil(outcome.error)
    }

    // Checkboxes and their defaults must pair up; otherwise the call fails before any alert is
    // shown.
    func testPolyModalRejectsMismatchedCheckboxDefaults() throws {
        register(try polyClass)
        let outcome = try callBlock("iterm2.get_poly_modal_alert",
                                    polyParameters(checkboxes: ["one", "two"], checkboxDefaults: [1]))
        XCTAssertEqual(outcome.called, 1)
        XCTAssertNil(outcome.result)
        let error = try XCTUnwrap(outcome.error as NSError?)
        XCTAssertEqual(error.domain, "iTermPolyModalAlertError")
        XCTAssertEqual(error.code, 1)
        XCTAssertEqual(error.localizedDescription,
                       Bundle.main.localizedString(forKey: "PolyModalAlert.CheckboxDefaultsMismatch",
                                                   value: "Number of checkboxes does not match number of defaults",
                                                   table: nil))
        XCTAssertEqual(Set(error.userInfo.keys), [NSLocalizedDescriptionKey])
    }

    // A script can send any JSON value as a combo box item, for example port numbers. Only
    // strings can be items, so a number fails the call with an error before any alert is shown,
    // instead of stopping the app.
    func testPolyModalRejectsAComboBoxItemThatIsNotAString() throws {
        register(try polyClass)
        var parameters = polyParameters()
        parameters["comboboxItems"] = ["8080", 8081]
        parameters["comboboxDefault"] = "8080"
        let outcome = try callBlock("iterm2.get_poly_modal_alert", parameters)
        XCTAssertEqual(outcome.called, 1)
        XCTAssertNil(outcome.result)
        let error = try XCTUnwrap(outcome.error as NSError?)
        XCTAssertEqual(error.domain, "iTermPolyModalAlertError")
        XCTAssertEqual(error.code, 2)
        XCTAssertEqual(Set(error.userInfo.keys), [NSLocalizedDescriptionKey])
    }

    // A checkbox default must be a number or a string holding one. A null, a list or a dictionary
    // fails the call with an error before any alert is shown, instead of stopping the app.
    func testPolyModalRejectsACheckboxDefaultThatIsNotANumberOrString() throws {
        register(try polyClass)
        let badDefaults: [Any] = [NSNull(), [1], ["on": 1]]
        for badDefault in badDefaults {
            let outcome = try callBlock("iterm2.get_poly_modal_alert",
                                        polyParameters(checkboxes: ["A", "B"],
                                                       checkboxDefaults: [1, badDefault]))
            XCTAssertEqual(outcome.called, 1, "\(badDefault)")
            XCTAssertNil(outcome.result, "\(badDefault)")
            let error = try XCTUnwrap(outcome.error as NSError?, "\(badDefault)")
            XCTAssertEqual(error.domain, "iTermPolyModalAlertError", "\(badDefault)")
            XCTAssertEqual(error.code, 3, "\(badDefault)")
            XCTAssertEqual(Set(error.userInfo.keys), [NSLocalizedDescriptionKey], "\(badDefault)")
        }
    }

    func testStackRectangle() throws {
        let cls = try polyClass
        func rect(combo: [Any], checks: [Any], textField: [Any], width: NSNumber) -> NSRect? {
            return cls.testStackRectangle?(["ignored"],
                                           comboboxItems: combo,
                                           checkboxes: checks,
                                           textFieldParams: textField,
                                           alertWidth: width)
        }
        XCTAssertEqual(rect(combo: [], checks: [], textField: [], width: 300), NSRect(x: 0, y: 0, width: 300, height: 0))
        XCTAssertEqual(rect(combo: ["a"], checks: [], textField: [], width: 300), NSRect(x: 0, y: 0, width: 300, height: 30))
        XCTAssertEqual(rect(combo: [], checks: [], textField: ["p", "d"], width: 300), NSRect(x: 0, y: 0, width: 300, height: 30))
        // A text field needs both a placeholder and a default value.
        XCTAssertEqual(rect(combo: [], checks: [], textField: ["p"], width: 300), NSRect(x: 0, y: 0, width: 300, height: 0))
        XCTAssertEqual(rect(combo: [], checks: [], textField: ["p", "d", "extra"], width: 300), NSRect(x: 0, y: 0, width: 300, height: 30))
        XCTAssertEqual(rect(combo: [], checks: ["1", "2", "3"], textField: [], width: 300), NSRect(x: 0, y: 0, width: 300, height: 75))
        XCTAssertEqual(rect(combo: ["a", "b"], checks: ["1", "2"], textField: ["p", "d"], width: 410),
                       NSRect(x: 0, y: 0, width: 410, height: 110))
        // The width is the number's integer value.
        XCTAssertEqual(rect(combo: [], checks: [], textField: [], width: 250.9), NSRect(x: 0, y: 0, width: 250, height: 0))
        XCTAssertEqual(rect(combo: [], checks: [], textField: [], width: -5), NSRect(x: 0, y: 0, width: -5, height: 0))
    }

    func testPolyModalCompletionPicksTheButtonByTag() throws {
        let cls = try polyClass
        let items = try makePolyModalItems()
        items.setValue(["Zero", "One", "Two"], forKey: "buttons")
        func button(_ tag: Int) -> Any? {
            return cls.testPolyModalCompletion?(items, tag: tag)["button"]
        }
        XCTAssertEqual(button(1000) as? String, "Zero")
        XCTAssertEqual(button(1001) as? String, "One")
        XCTAssertEqual(button(1002) as? String, "Two")
        XCTAssertNil(button(1003))
        XCTAssertNil(button(999))
        XCTAssertNil(button(NSApplication.ModalResponse.abort.rawValue))
        XCTAssertNil(button(NSApplication.ModalResponse.stop.rawValue))
    }

    // Whatever the buttons array holds at the index is given back, even if it is not a string.
    func testPolyModalCompletionGivesANonStringButtonAsItIs() throws {
        let items = try makePolyModalItems()
        items.setValue(["Zero", 7], forKey: "buttons")
        let result = try XCTUnwrap(try polyClass.testPolyModalCompletion?(items, tag: 1001))
        XCTAssertEqual(result["button"] as? NSNumber, 7)
    }

    func testPolyModalCompletionWithNothingGivesAnEmptyDictionary() throws {
        let items = try makePolyModalItems()
        let result = try XCTUnwrap(try polyClass.testPolyModalCompletion?(items, tag: 1000))
        XCTAssertEqual(result.count, 0)
    }

    func testPolyModalCompletionDescribesEveryControl() throws {
        let items = try makePolyModalItems()
        items.setValue(["OK", "Cancel"], forKey: "buttons")
        let textField = NSTextField(frame: .zero)
        textField.stringValue = "entered"
        items.setValue(textField, forKey: "textField")
        items.setValue([checkbox("first", state: .on),
                        checkbox("second", state: .off),
                        checkbox("third", state: .on),
                        checkbox("fourth", state: .mixed)],
                       forKey: "checkboxes")
        let comboBox = NSComboBox()
        comboBox.addItems(withObjectValues: ["red", "green", "blue"])
        comboBox.selectItem(at: 1)
        items.setValue(comboBox, forKey: "comboBox")

        let result = try XCTUnwrap(try polyClass.testPolyModalCompletion?(items, tag: 1001))
        XCTAssertEqual(result.count, 4)
        XCTAssertEqual(result["button"] as? String, "Cancel")
        XCTAssertEqual(result["tf_text"] as? String, "entered")
        XCTAssertEqual(result["checks"] as? [String], ["first", "third"])
        XCTAssertEqual(result["combo"] as? String, "green")

        // The keys come back in the order an NSMutableDictionary filled in the same order gives,
        // which is the same on every launch; scripts see the result's keys in this order.
        let reference = NSMutableDictionary()
        reference["button"] = 1
        reference["tf_text"] = 1
        reference["checks"] = 1
        reference["combo"] = 1
        XCTAssertEqual(result.allKeys as? [String], reference.allKeys as? [String])
    }

    func testPolyModalCompletionWithNoSelectionsOrChecks() throws {
        let items = try makePolyModalItems()
        items.setValue([checkbox("first", state: .off)], forKey: "checkboxes")
        let comboBox = NSComboBox()
        comboBox.addItems(withObjectValues: ["red", "green"])
        items.setValue(comboBox, forKey: "comboBox")

        let result = try XCTUnwrap(try polyClass.testPolyModalCompletion?(items, tag: 1000))
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result["checks"] as? [String], [])
        XCTAssertEqual(result["combo"] as? String, "")
    }

    func testAddComboBoxSelectsTheDefault() throws {
        let items = try makePolyModalItems()
        let stackViews = NSMutableArray()
        try polyClass.testAddComboBox?(items: ["x", "y", "z"], defaultItem: "y", stackViews: stackViews, polyModalItems: items)
        let comboBox = try XCTUnwrap(items.value(forKey: "comboBox") as? NSComboBox)
        XCTAssertEqual(comboBox.objectValues as? [String], ["x", "y", "z"])
        XCTAssertEqual(comboBox.indexOfSelectedItem, 1)
        XCTAssertEqual(stackViews.count, 1)
        XCTAssertTrue(stackViews.firstObject as AnyObject === comboBox)
    }

    func testAddComboBoxWithAnUnknownDefaultSelectsNothing() throws {
        let items = try makePolyModalItems()
        let stackViews = NSMutableArray()
        try polyClass.testAddComboBox?(items: ["x", "y"], defaultItem: "w", stackViews: stackViews, polyModalItems: items)
        let comboBox = try XCTUnwrap(items.value(forKey: "comboBox") as? NSComboBox)
        XCTAssertEqual(comboBox.objectValues as? [String], ["x", "y"])
        XCTAssertEqual(comboBox.indexOfSelectedItem, -1)
    }

    func testAddComboBoxWithNoItemsAddsNothing() throws {
        let items = try makePolyModalItems()
        let stackViews = NSMutableArray()
        try polyClass.testAddComboBox?(items: [], defaultItem: "w", stackViews: stackViews, polyModalItems: items)
        XCTAssertNil(items.value(forKey: "comboBox"))
        XCTAssertEqual(stackViews.count, 0)
    }

    // The accessory is a vertical stack of the combo box (made earlier), the checkboxes and the
    // text field, sized by stackRectangle, and the text field gets the keyboard focus.
    func testAddAccessoryBuildsTheStack() throws {
        let alert = NSAlert()
        let items = try makePolyModalItems()
        let comboBox = NSComboBox()
        let stackViews = NSMutableArray(object: comboBox)
        try polyClass.testAddAccessory?(to: alert,
                                        buttons: ["OK"],
                                        checkboxes: ["Check one", "Check two", "Check three"],
                                        checkboxDefaults: [1, 0, "1"],
                                        comboboxItems: ["a"],
                                        textFieldParams: ["The placeholder", "The default"],
                                        alertWidth: 320,
                                        stackViews: stackViews,
                                        polyModalItems: items)
        let stackView = try XCTUnwrap(alert.accessoryView as? NSStackView)
        XCTAssertEqual(stackView.orientation, .vertical)
        XCTAssertEqual(stackView.alignment, .left)
        XCTAssertEqual(stackView.distribution, .fill)
        XCTAssertTrue(stackView.clipsToBounds)
        XCTAssertTrue(stackView.translatesAutoresizingMaskIntoConstraints)
        XCTAssertEqual(stackView.frame, NSRect(x: 0, y: 0, width: 320, height: 135))

        let checkboxes = try XCTUnwrap(items.value(forKey: "checkboxes") as? [NSButton])
        XCTAssertEqual(checkboxes.map(\.title), ["Check one", "Check two", "Check three"])
        XCTAssertEqual(checkboxes.map(\.state), [.on, .off, .on])
        // NSButton has no getter for its type, so each checkbox's cell is compared with the cell
        // of a button made a switch, which a push button's cell does not match.
        let switchCell = try XCTUnwrap(checkbox("reference", state: .off).cell as? NSButtonCell)
        let pushCell = try XCTUnwrap(NSButton(frame: .zero).cell as? NSButtonCell)
        XCTAssertNotEqual(pushCell.showsStateBy, switchCell.showsStateBy)
        // The stack view turns off translatesAutoresizingMaskIntoConstraints for its arranged
        // views, so whether a checkbox had it on before is not visible afterwards.
        for checkbox in checkboxes {
            let cell = try XCTUnwrap(checkbox.cell as? NSButtonCell)
            XCTAssertEqual(cell.showsStateBy, switchCell.showsStateBy)
            XCTAssertEqual(cell.highlightsBy, switchCell.highlightsBy)
        }

        let textField = try XCTUnwrap(items.value(forKey: "textField") as? NSTextField)
        XCTAssertEqual(textField.stringValue, "The default")
        XCTAssertEqual(textField.placeholderString, "The placeholder")
        XCTAssertTrue(textField.isEditable)
        XCTAssertTrue(textField.isSelectable)

        let arranged = stackView.arrangedSubviews
        XCTAssertEqual(arranged.count, 5)
        XCTAssertTrue(arranged[0] === comboBox)
        XCTAssertTrue(arranged[1] === checkboxes[0])
        XCTAssertTrue(arranged[2] === checkboxes[1])
        XCTAssertTrue(arranged[3] === checkboxes[2])
        XCTAssertTrue(arranged[4] === textField)
        XCTAssertEqual(stackViews.count, 5)

        // A text field that becomes first responder hands the keyboard to the window's field
        // editor, whose delegate is the text field.
        let responder = alert.window.firstResponder
        XCTAssertTrue(responder === textField || (responder as? NSTextView)?.delegate === textField)
    }

    func testAddAccessoryWithoutCheckboxesOrTextField() throws {
        let alert = NSAlert()
        let items = try makePolyModalItems()
        let stackViews = NSMutableArray()
        try polyClass.testAddAccessory?(to: alert,
                                        buttons: ["OK"],
                                        checkboxes: [],
                                        checkboxDefaults: [],
                                        comboboxItems: [],
                                        textFieldParams: ["Only a placeholder"],
                                        alertWidth: 200,
                                        stackViews: stackViews,
                                        polyModalItems: items)
        let stackView = try XCTUnwrap(alert.accessoryView as? NSStackView)
        XCTAssertEqual(stackView.arrangedSubviews.count, 0)
        XCTAssertEqual(stackView.frame, NSRect(x: 0, y: 0, width: 200, height: 0))
        XCTAssertNil(items.value(forKey: "checkboxes"))
        XCTAssertNil(items.value(forKey: "textField"))
        XCTAssertNil(items.value(forKey: "comboBox"))
    }

    // A script may put any value in the arrays, not only strings. A number or a null as the text
    // field's default value shows as the text field formats it, and the result gives that text
    // back; a placeholder that is not a string shows none; a checkbox whose title is not a string
    // has an empty title, which is what the result lists when it is checked.
    func testAddAccessoryWithElementsThatAreNotStrings() throws {
        func accessory(checkboxes: [Any],
                       checkboxDefaults: [Any],
                       textFieldParams: [Any]) throws -> (items: NSObject, textField: NSTextField) {
            let items = try makePolyModalItems()
            try polyClass.testAddAccessory?(to: NSAlert(),
                                            buttons: ["OK"],
                                            checkboxes: checkboxes,
                                            checkboxDefaults: checkboxDefaults,
                                            comboboxItems: [],
                                            textFieldParams: textFieldParams,
                                            alertWidth: 200,
                                            stackViews: NSMutableArray(),
                                            polyModalItems: items)
            let textField = try XCTUnwrap(items.value(forKey: "textField") as? NSTextField)
            return (items, textField)
        }

        let withNumber = try accessory(checkboxes: [7, "Real"],
                                       checkboxDefaults: [1, true],
                                       textFieldParams: [5, 42])
        XCTAssertEqual(withNumber.textField.stringValue, "42")
        XCTAssertNil(withNumber.textField.placeholderString)
        let checkboxes = try XCTUnwrap(withNumber.items.value(forKey: "checkboxes") as? [NSButton])
        XCTAssertEqual(checkboxes.map(\.title), ["", "Real"])
        XCTAssertEqual(checkboxes.map(\.state), [.on, .on])
        let result = try XCTUnwrap(try polyClass.testPolyModalCompletion?(withNumber.items, tag: 1000))
        XCTAssertEqual(result["tf_text"] as? String, "42")
        XCTAssertEqual(result["checks"] as? [String], ["", "Real"])

        let withNull = try accessory(checkboxes: [],
                                     checkboxDefaults: [],
                                     textFieldParams: [NSNull(), NSNull()])
        XCTAssertEqual(withNull.textField.stringValue, "<null>")
        XCTAssertNil(withNull.textField.placeholderString)
    }
}
