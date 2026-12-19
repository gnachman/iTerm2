//
//  iTermStatusBarKnobNumericViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarKnobNumericViewController, the
//  status bar setup's control for a number knob: a label, a text field and a
//  stepper loaded from iTermStatusBarKnobNumericViewController.xib, whose
//  value is a number. The tests reach the class by its runtime name and send
//  its selectors through AnyObject optional calls, so they run unchanged
//  against a Swift class with the same runtime name and selectors.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// Swift names for the class's selectors. Nothing conforms to this protocol;
// it exists so that an optional call on AnyObject sends the selector named in
// each @objc attribute.
@objc private protocol iTermStatusBarKnobNumericTestSelectors {
    @objc(value)
    func knobNumericTest_value() -> Any?
    @objc(setValue:)
    func knobNumericTest_setValue(_ value: Any?)
    @objc(setDescription:placeholder:)
    func knobNumericTest_setDescription(_ description: String, placeholder: String?)
    @objc(controlOffset)
    func knobNumericTest_controlOffset() -> CGFloat
    @objc(sizeToFit)
    func knobNumericTest_sizeToFit()
    @objc(label)
    func knobNumericTest_label() -> NSTextField?
    @objc(textField)
    func knobNumericTest_textField() -> NSTextField?
    @objc(stepper)
    func knobNumericTest_stepper() -> NSStepper?
    @objc(stepperAction:)
    func knobNumericTest_stepperAction(_ sender: Any?)
    @objc(controlTextDidChange:)
    func knobNumericTest_controlTextDidChange(_ notification: Notification)
    @objc(controlTextDidEndEditing:)
    func knobNumericTest_controlTextDidEndEditing(_ notification: Notification)
    @objc(control:textView:doCommandBySelector:)
    func knobNumericTest_control(_ control: NSControl,
                                 textView: NSTextView,
                                 doCommandBy selector: Selector) -> Bool
}

// A window that records the sheets ended on it instead of ending them.
private final class KnobNumericTestParentWindow: NSWindow {
    var endedSheets: [(NSWindow, NSApplication.ModalResponse)] = []

    override func endSheet(_ sheetWindow: NSWindow, returnCode: NSApplication.ModalResponse) {
        endedSheets.append((sheetWindow, returnCode))
    }
}

// A window that reports a chosen window as its sheet parent, so that the code
// under test sees a sheet without one being shown.
private final class KnobNumericTestSheetWindow: NSWindow {
    var fakeSheetParent: NSWindow?

    override var sheetParent: NSWindow? {
        return fakeSheetParent
    }
}

final class iTermStatusBarKnobNumericViewControllerTests: XCTestCase {
    private let unitClassName = "iTermStatusBarKnobNumericViewController"

    private func unitClass() throws -> AnyClass {
        return try XCTUnwrap(NSClassFromString(unitClassName))
    }

    // The controller is made as iTermStatusBarSetupKnobsViewController makes
    // it, with -init, which loads the nib named after the class.
    private func makeController() throws -> NSViewController {
        let cls = try XCTUnwrap(unitClass() as? NSViewController.Type)
        return cls.init()
    }

    private func loadedController() throws -> NSViewController {
        let controller = try makeController()
        _ = controller.view
        return controller
    }

    private func value(_ controller: NSViewController) throws -> Any? {
        let result: Any?? = (controller as AnyObject).knobNumericTest_value?()
        return try XCTUnwrap(result, "the controller does not respond to -value")
    }

    private func setValue(_ controller: NSViewController, _ value: Any?) {
        let sent: Void? = (controller as AnyObject).knobNumericTest_setValue?(value)
        XCTAssertNotNil(sent, "the controller does not respond to -setValue:")
    }

    private func controlOffset(_ controller: NSViewController) throws -> CGFloat {
        return try XCTUnwrap((controller as AnyObject).knobNumericTest_controlOffset?(),
                             "the controller does not respond to -controlOffset")
    }

    private func setDescription(_ controller: NSViewController, _ description: String, placeholder: String?) {
        let sent: Void? = (controller as AnyObject).knobNumericTest_setDescription?(description,
                                                                                    placeholder: placeholder)
        XCTAssertNotNil(sent, "the controller does not respond to -setDescription:placeholder:")
    }

    private func sizeToFit(_ controller: NSViewController) {
        let sent: Void? = (controller as AnyObject).knobNumericTest_sizeToFit?()
        XCTAssertNotNil(sent, "the controller does not respond to -sizeToFit")
    }

    private func label(_ controller: NSViewController) throws -> NSTextField {
        let result: NSTextField?? = (controller as AnyObject).knobNumericTest_label?()
        let responded = try XCTUnwrap(result, "the controller does not respond to -label")
        return try XCTUnwrap(responded, "the label outlet is not connected")
    }

    private func textField(_ controller: NSViewController) throws -> NSTextField {
        let result: NSTextField?? = (controller as AnyObject).knobNumericTest_textField?()
        let responded = try XCTUnwrap(result, "the controller does not respond to -textField")
        return try XCTUnwrap(responded, "the textField outlet is not connected")
    }

    private func stepper(_ controller: NSViewController) throws -> NSStepper {
        let result: NSStepper?? = (controller as AnyObject).knobNumericTest_stepper?()
        let responded = try XCTUnwrap(result, "the controller does not respond to -stepper")
        return try XCTUnwrap(responded, "the stepper outlet is not connected")
    }

    private func stepperAction(_ controller: NSViewController, sender: Any?) {
        let sent: Void? = (controller as AnyObject).knobNumericTest_stepperAction?(sender)
        XCTAssertNotNil(sent, "the controller does not respond to -stepperAction:")
    }

    private func textDidChange(_ controller: NSViewController, _ control: NSControl) {
        let notification = Notification(name: NSControl.textDidChangeNotification, object: control)
        let sent: Void? = (controller as AnyObject).knobNumericTest_controlTextDidChange?(notification)
        XCTAssertNotNil(sent, "the controller does not respond to -controlTextDidChange:")
    }

    private func textDidEndEditing(_ controller: NSViewController, _ control: NSControl) {
        let notification = Notification(name: NSControl.textDidEndEditingNotification, object: control)
        let sent: Void? = (controller as AnyObject).knobNumericTest_controlTextDidEndEditing?(notification)
        XCTAssertNotNil(sent, "the controller does not respond to -controlTextDidEndEditing:")
    }

    private func doCommand(_ controller: NSViewController, _ selector: Selector) throws -> Bool {
        let control = try textField(controller)
        return try XCTUnwrap((controller as AnyObject).knobNumericTest_control?(control,
                                                                              textView: NSTextView(),
                                                                              doCommandBy: selector),
                             "the controller does not respond to -control:textView:doCommandBySelector:")
    }

    // The text a text field shows after its doubleValue is set to `number`,
    // found by asking a text field of the same kind.
    private func formatted(_ number: Double) -> String {
        let reference = NSTextField()
        reference.doubleValue = number
        return reference.stringValue
    }

    private func number(_ value: Any?, file: StaticString = #filePath, line: UInt = #line) throws -> NSNumber {
        return try XCTUnwrap(value as? NSNumber, "the value is not a number: \(String(describing: value))",
                             file: file, line: line)
    }

    private func encoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)) else {
            return nil
        }
        guard let types = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: types)
    }

    private func propertyAttributes(_ cls: AnyClass, _ name: String) throws -> [String] {
        // SWIFT-MIGRATION-UNSAFE(system): class_getProperty, an Objective-C runtime function, takes the property's name as a C string, and Swift has no other way to look up a property's attributes.
        let property = try XCTUnwrap(class_getProperty(cls, name), "no property \(name)")
        let attributes = try XCTUnwrap(property_getAttributes(property))
        return String(cString: attributes).split(separator: ",").map(String.init)
    }

    // MARK: - The runtime interface

    func testRuntimeInterface() throws {
        let cls: AnyClass = try unitClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSViewController.self)
        let knobProtocol = try XCTUnwrap(NSProtocolFromString("iTermStatusBarKnobViewController"))
        XCTAssertTrue(class_conformsToProtocol(cls, knobProtocol))
        XCTAssertTrue(class_conformsToProtocol(cls, NSControlTextEditingDelegate.self))
        XCTAssertEqual(encoding(cls, "value"), "@16@0:8")
        XCTAssertEqual(encoding(cls, "setValue:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "setDescription:placeholder:"), "v32@0:8@16@24")
        XCTAssertEqual(encoding(cls, "controlOffset"), "d16@0:8")
        XCTAssertEqual(encoding(cls, "sizeToFit"), "v16@0:8")
        XCTAssertEqual(encoding(cls, "setHelpURL:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "stepperAction:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "controlTextDidChange:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "controlTextDidEndEditing:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "control:textView:doCommandBySelector:"), "B40@0:8@16@24:32")
        XCTAssertEqual(encoding(cls, "insertNewline:"), "v24@0:8@16")
        for (name, type) in [("label", "NSTextField"), ("textField", "NSTextField"), ("stepper", "NSStepper")] {
            XCTAssertEqual(encoding(cls, name), "@16@0:8", name)
            let parts = try propertyAttributes(cls, name)
            XCTAssertEqual(parts.first, "T@\"\(type)\"", name)
            XCTAssertTrue(parts.contains("&"), name)
            XCTAssertTrue(parts.contains("N"), name)
            XCTAssertFalse(parts.contains("R"), name)
        }
    }

    // MARK: - The xib

    // The xib names the class as File's Owner, connects the label, the text
    // field, the stepper and the view, sends stepperAction: from both the
    // stepper and the text field, and makes the controller the text field's
    // delegate.
    func testInitLoadsTheXibAndConnectsTheOutletsAndActions() throws {
        let controller = try makeController()
        XCTAssertEqual(NSStringFromClass(type(of: controller)), unitClassName)
        let view = controller.view
        let label = try label(controller)
        let textField = try textField(controller)
        let stepper = try stepper(controller)
        XCTAssertTrue(label.isDescendant(of: view))
        XCTAssertTrue(textField.isDescendant(of: view))
        XCTAssertTrue(stepper.isDescendant(of: view))
        let stepperAction = NSSelectorFromString("stepperAction:")
        XCTAssertTrue(stepper.target === controller)
        XCTAssertEqual(stepper.action, stepperAction)
        XCTAssertTrue(textField.target === controller)
        XCTAssertEqual(textField.action, stepperAction)
        XCTAssertTrue(controller.responds(to: stepperAction))
        XCTAssertTrue(textField.delegate === controller)
    }

    func testViewDidLoadTurnsOffAutoresizingAndRemovesTheStepperLimits() throws {
        let controller = try loadedController()
        XCTAssertFalse(controller.view.autoresizesSubviews)
        let stepper = try stepper(controller)
        XCTAssertEqual(stepper.maxValue, .infinity)
        XCTAssertEqual(stepper.minValue, -.infinity)
    }

    // MARK: - The value

    // With nothing set, the value is nil, and loading the view shows it as
    // zero.
    func testNothingSetShowsZero() throws {
        let controller = try makeController()
        XCTAssertNil(try value(controller))
        _ = controller.view
        XCTAssertNil(try value(controller))
        XCTAssertEqual(try textField(controller).stringValue, formatted(0))
        XCTAssertEqual(try stepper(controller).doubleValue, 0)
    }

    // The value is the object that was set, shown in the text field and the
    // stepper.
    func testSetValueShowsTheNumber() throws {
        let controller = try loadedController()
        let number = NSNumber(value: 2.5)
        setValue(controller, number)
        XCTAssertTrue(try value(controller) as AnyObject === number)
        XCTAssertEqual(try textField(controller).stringValue, formatted(2.5))
        XCTAssertEqual(try stepper(controller).doubleValue, 2.5)
    }

    // Infinity is shown with the infinity sign, not as the text field would
    // format it.
    func testInfinityIsShownWithTheInfinitySign() throws {
        let controller = try loadedController()
        setValue(controller, NSNumber(value: Double.infinity))
        XCTAssertEqual(try textField(controller).stringValue, "∞")
        XCTAssertEqual(try stepper(controller).doubleValue, .infinity)
        setValue(controller, NSNumber(value: -Double.infinity))
        XCTAssertEqual(try textField(controller).stringValue, "-∞")
        XCTAssertEqual(try stepper(controller).doubleValue, -.infinity)
    }

    // A value set before the view loads is kept and shown once it does.
    func testValueSetBeforeLoadingIsShownAfterLoading() throws {
        let controller = try makeController()
        let number = NSNumber(value: 7)
        setValue(controller, number)
        XCTAssertFalse(controller.isViewLoaded)
        _ = controller.view
        XCTAssertTrue(try value(controller) as AnyObject === number)
        XCTAssertEqual(try textField(controller).stringValue, formatted(7))
        XCTAssertEqual(try stepper(controller).doubleValue, 7)
    }

    // The value is shown again while the stepper still has the xib's range,
    // 0 to 100, and only then are the limits removed, so a larger value set
    // before loading is shown in full in the text field but the stepper keeps
    // what that range allowed.
    func testValueShownOnLoadIsLimitedByTheXibsStepperRange() throws {
        let controller = try makeController()
        setValue(controller, NSNumber(value: 500))
        _ = controller.view
        let stepper = try stepper(controller)
        let reference = NSStepper()
        reference.minValue = 0
        reference.maxValue = 100
        reference.valueWraps = stepper.valueWraps
        reference.doubleValue = 500
        XCTAssertNotEqual(reference.doubleValue, 500)
        XCTAssertEqual(stepper.doubleValue, reference.doubleValue)
        XCTAssertEqual(try textField(controller).stringValue, formatted(500))
        // After loading the limits are gone and a large value is kept whole.
        setValue(controller, NSNumber(value: 500))
        XCTAssertEqual(stepper.doubleValue, 500)
    }

    // A value that is a string, as a hand-written knob default can be, is
    // read with -doubleValue and kept as it was given.
    func testStringValueIsShownAsItsNumber() throws {
        let controller = try loadedController()
        let string = NSString(string: "2.5")
        setValue(controller, string)
        XCTAssertTrue(try value(controller) as AnyObject === string)
        XCTAssertEqual(try textField(controller).stringValue, formatted(2.5))
        XCTAssertEqual(try stepper(controller).doubleValue, 2.5)
    }

    // MARK: - The stepper action

    // The stepper sends stepperAction:, which takes the stepper's value as a
    // number and shows it in the text field.
    func testStepperActionFromTheStepper() throws {
        let controller = try loadedController()
        let stepper = try stepper(controller)
        stepper.doubleValue = 6
        stepperAction(controller, sender: stepper)
        XCTAssertEqual(try number(try value(controller)), NSNumber(value: 6))
        XCTAssertEqual(try textField(controller).stringValue, formatted(6))
    }

    // The text field sends the same action when editing ends; the value is
    // the field's number, and the stepper follows.
    func testStepperActionFromTheTextField() throws {
        let controller = try loadedController()
        let textField = try textField(controller)
        textField.stringValue = "8.5"
        stepperAction(controller, sender: textField)
        XCTAssertEqual(try number(try value(controller)), NSNumber(value: 8.5))
        XCTAssertEqual(try stepper(controller).doubleValue, 8.5)
        XCTAssertEqual(textField.stringValue, formatted(8.5))
    }

    // MARK: - Editing the text field

    // Each change to the text takes its number as the value and moves the
    // stepper, but leaves the text as the user typed it.
    func testTextChangeSetsTheValueAndTheStepperButNotTheText() throws {
        let controller = try loadedController()
        setValue(controller, NSNumber(value: 1))
        let textField = try textField(controller)
        textField.stringValue = " 12"
        textDidChange(controller, textField)
        XCTAssertEqual(try number(try value(controller)), NSNumber(value: 12))
        XCTAssertEqual(try stepper(controller).doubleValue, 12)
        XCTAssertEqual(textField.stringValue, " 12")
    }

    // The text is read with -it_localizedDoubleValue, which knows the
    // infinity sign and gives zero for text that is not a number.
    func testTextChangeReadsTheInfinitySignAndGivesZeroForOtherText() throws {
        let controller = try loadedController()
        let textField = try textField(controller)
        textField.stringValue = "∞"
        textDidChange(controller, textField)
        XCTAssertEqual(try number(try value(controller)).doubleValue, .infinity)
        XCTAssertEqual(try stepper(controller).doubleValue, .infinity)
        textField.stringValue = "-∞"
        textDidChange(controller, textField)
        XCTAssertEqual(try number(try value(controller)).doubleValue, -.infinity)
        textField.stringValue = "abc"
        textDidChange(controller, textField)
        XCTAssertEqual(try number(try value(controller)), NSNumber(value: 0))
        XCTAssertEqual(try stepper(controller).doubleValue, 0)
    }

    // When editing ends the control shows the value as a number, replacing
    // whatever text is left.
    func testEndEditingShowsTheValue() throws {
        let controller = try loadedController()
        setValue(controller, NSNumber(value: 4))
        let textField = try textField(controller)
        textField.stringValue = "junk"
        textDidEndEditing(controller, textField)
        XCTAssertEqual(textField.stringValue, formatted(4))
        XCTAssertEqual(textField.doubleValue, 4)
    }

    // A string value is read with -doubleValue when editing ends, too.
    func testEndEditingShowsAStringValueAsItsNumber() throws {
        let controller = try loadedController()
        setValue(controller, NSString(string: "3.25"))
        let textField = try textField(controller)
        textField.stringValue = "junk"
        textDidEndEditing(controller, textField)
        XCTAssertEqual(textField.stringValue, formatted(3.25))
    }

    // MARK: - Layout

    func testControlOffsetIsTheTextFieldsLeftEdge() throws {
        let controller = try loadedController()
        XCTAssertEqual(try controlOffset(controller), try textField(controller).frame.minX)
        // The xib places the text field at x = 169.
        XCTAssertEqual(try controlOffset(controller), 169)
    }

    // Before the view loads there is no text field, and the offset is zero.
    func testControlOffsetIsZeroBeforeTheViewLoads() throws {
        let controller = try makeController()
        XCTAssertEqual(try controlOffset(controller), 0)
        XCTAssertFalse(controller.isViewLoaded)
    }

    // The label is sized to fit its text, the text field and the stepper
    // keep their distances and sizes, and the view ends at the stepper's
    // right edge while keeping its origin and height.
    func testSetDescriptionSetsTheLabelAndLaysOut() throws {
        let controller = try loadedController()
        let view = controller.view
        let label = try label(controller)
        let textField = try textField(controller)
        let stepper = try stepper(controller)
        view.setFrameOrigin(NSPoint(x: 10, y: 20))
        let labelToField = textField.frame.minX - label.frame.maxX
        let fieldToStepper = stepper.frame.minX - textField.frame.maxX
        let fieldFrame = textField.frame
        let stepperFrame = stepper.frame
        let viewHeight = view.frame.height

        setDescription(controller, "A considerably longer description than the xib's", placeholder: "ignored")

        XCTAssertEqual(label.stringValue, "A considerably longer description than the xib's")
        // The xib's label is 163 points wide; the longer text widens it.
        XCTAssertGreaterThan(label.frame.width, 163)
        XCTAssertEqual(textField.frame.minX, label.frame.maxX + labelToField, accuracy: 0.001)
        XCTAssertEqual(textField.frame.minY, fieldFrame.minY)
        XCTAssertEqual(textField.frame.size, fieldFrame.size)
        XCTAssertEqual(stepper.frame.minX, textField.frame.maxX + fieldToStepper, accuracy: 0.001)
        XCTAssertEqual(stepper.frame.minY, stepperFrame.minY)
        XCTAssertEqual(stepper.frame.size, stepperFrame.size)
        XCTAssertEqual(view.frame.width, stepper.frame.maxX, accuracy: 0.001)
        XCTAssertEqual(view.frame.height, viewHeight)
        XCTAssertEqual(view.frame.origin, NSPoint(x: 10, y: 20))
        XCTAssertEqual(try controlOffset(controller), textField.frame.minX)
    }

    // The setup controller passes the knob's placeholder, which may be nil;
    // it is ignored.
    func testSetDescriptionAcceptsANilPlaceholder() throws {
        let controller = try loadedController()
        setDescription(controller, "Width:", placeholder: nil)
        XCTAssertEqual(try label(controller).stringValue, "Width:")
        XCTAssertEqual(try textField(controller).placeholderString, nil)
    }

    // -sizeToFit, which the protocol also declares, lays out the same way
    // for text set on the label directly, and a shorter text narrows it.
    func testSizeToFitFollowsTheLabelsText() throws {
        let controller = try loadedController()
        let view = controller.view
        let label = try label(controller)
        let textField = try textField(controller)
        let stepper = try stepper(controller)
        let labelToField = textField.frame.minX - label.frame.maxX
        let fieldToStepper = stepper.frame.minX - textField.frame.maxX

        label.stringValue = "X"
        sizeToFit(controller)

        XCTAssertLessThan(label.frame.width, 163)
        XCTAssertEqual(textField.frame.minX, label.frame.maxX + labelToField, accuracy: 0.001)
        XCTAssertEqual(stepper.frame.minX, textField.frame.maxX + fieldToStepper, accuracy: 0.001)
        XCTAssertEqual(view.frame.width, stepper.frame.maxX, accuracy: 0.001)
    }

    // MARK: - Key binding commands from the text field

    // Return in the text field reaches the delegate as insertNewline:, which
    // the controller performs: it ends the sheet its view is in with OK.
    func testReturnEndsTheSheetWithOK() throws {
        let controller = try loadedController()
        let parent = KnobNumericTestParentWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100),
                                                 styleMask: [.titled],
                                                 backing: .buffered,
                                                 defer: true)
        parent.isReleasedWhenClosed = false
        let sheet = KnobNumericTestSheetWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 50),
                                               styleMask: [.titled],
                                               backing: .buffered,
                                               defer: true)
        sheet.isReleasedWhenClosed = false
        sheet.fakeSheetParent = parent
        sheet.contentView?.addSubview(controller.view)

        XCTAssertTrue(try doCommand(controller, #selector(NSResponder.insertNewline(_:))))

        XCTAssertEqual(parent.endedSheets.count, 1)
        XCTAssertTrue(parent.endedSheets.first?.0 === sheet)
        XCTAssertEqual(parent.endedSheets.first?.1, .OK)
    }

    // In a window that is not a sheet, Return is still taken by the
    // controller and does nothing else.
    func testReturnOutsideASheetIsHandled() throws {
        let controller = try loadedController()
        let window = KnobNumericTestSheetWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 50),
                                                styleMask: [.titled],
                                                backing: .buffered,
                                                defer: true)
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(controller.view)
        XCTAssertNil(window.sheetParent)
        XCTAssertTrue(try doCommand(controller, #selector(NSResponder.insertNewline(_:))))
    }

    // A command the controller does not implement is left to the field
    // editor.
    func testCommandTheControllerDoesNotImplementIsNotHandled() throws {
        let controller = try loadedController()
        let parent = KnobNumericTestParentWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 100),
                                                 styleMask: [.titled],
                                                 backing: .buffered,
                                                 defer: true)
        parent.isReleasedWhenClosed = false
        let sheet = KnobNumericTestSheetWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 50),
                                               styleMask: [.titled],
                                               backing: .buffered,
                                               defer: true)
        sheet.isReleasedWhenClosed = false
        sheet.fakeSheetParent = parent
        sheet.contentView?.addSubview(controller.view)

        let selector = NSSelectorFromString("knobNumericTestCommandNobodyImplements:")
        XCTAssertFalse(controller.responds(to: selector))
        XCTAssertFalse(try doCommand(controller, selector))
        XCTAssertTrue(parent.endedSheets.isEmpty)
    }
}
