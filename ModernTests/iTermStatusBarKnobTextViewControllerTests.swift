//
//  iTermStatusBarKnobTextViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarKnobTextViewController, the
//  status bar setup's control for a text knob and for an invocation knob: a
//  label and a text field loaded from iTermStatusBarKnobTextViewController.xib,
//  with an optional help button. The tests call the class and its knob
//  protocol directly, so they compile unchanged against the Objective-C class
//  and against a Swift class with the same name, initializers and selectors.
//  Two calls are sent by selector, through the protocol below.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// Selectors the tests send through AnyObject optional calls. Nothing
// conforms to this protocol. The class declares no protocol for
// -control:textView:doCommandBySelector:, and the knob protocol's
// -setDescription:placeholder: is imported with a nonnull placeholder, which
// a typed call cannot pass as nil although the setup controller can.
@objc private protocol iTermStatusBarKnobTextTestSelectors {
    @objc(setDescription:placeholder:)
    func knobTextTest_setDescription(_ description: String, placeholder: String?)
    @objc(control:textView:doCommandBySelector:)
    func knobTextTest_control(_ control: NSControl,
                              textView: NSTextView,
                              doCommandBy selector: Selector) -> Bool
}

// A window that records the sheets ended on it instead of ending them.
private final class KnobTextTestParentWindow: NSWindow {
    var endedSheets: [(NSWindow, NSApplication.ModalResponse)] = []

    override func endSheet(_ sheetWindow: NSWindow, returnCode: NSApplication.ModalResponse) {
        endedSheets.append((sheetWindow, returnCode))
    }
}

// A window that reports a chosen window as its sheet parent, so that the code
// under test sees a sheet without one being shown.
private final class KnobTextTestSheetWindow: NSWindow {
    var fakeSheetParent: NSWindow?

    override var sheetParent: NSWindow? {
        return fakeSheetParent
    }
}

final class iTermStatusBarKnobTextViewControllerTests: XCTestCase {
    private let unitClassName = "iTermStatusBarKnobTextViewController"

    // The xib's text field is 307 points wide, at x = 169, and its label is
    // 163 points wide, at x = 0.
    private let xibTextFieldWidth: CGFloat = 307
    private let xibLabelWidth: CGFloat = 163

    private func unitClass() throws -> AnyClass {
        return try XCTUnwrap(NSClassFromString(unitClassName))
    }

    // The controller is made as iTermStatusBarSetupKnobsViewController makes
    // it for a text knob, with -init. Its view is loaded when it is first
    // asked for, from the xib named after the class.
    private func makeController() -> iTermStatusBarKnobTextViewController {
        return iTermStatusBarKnobTextViewController()
    }

    // The controller as iTermStatusBarSetupKnobsViewController makes it for
    // an invocation knob.
    private func makeInvocationController() -> iTermStatusBarKnobTextViewController {
        return iTermStatusBarKnobTextViewController(invocationSuggester: ())
    }

    private func loadedController() -> iTermStatusBarKnobTextViewController {
        let controller = makeController()
        _ = controller.view
        return controller
    }

    // The knob protocol through which the setup controller uses the class.
    private func knob(_ controller: iTermStatusBarKnobTextViewController) -> iTermStatusBarKnobViewController {
        return controller
    }

    private func value(_ controller: iTermStatusBarKnobTextViewController) -> Any? {
        return knob(controller).value()
    }

    private func setValue(_ controller: iTermStatusBarKnobTextViewController, _ value: Any?) {
        knob(controller).setValue(value)
    }

    private func controlOffset(_ controller: iTermStatusBarKnobTextViewController) -> CGFloat {
        return knob(controller).controlOffset()
    }

    private func setDescription(_ controller: iTermStatusBarKnobTextViewController,
                                _ description: String,
                                placeholder: String) {
        knob(controller).setDescription(description, placeholder: placeholder)
    }

    // Sends -setDescription:placeholder: with a nil placeholder, as the setup
    // controller does for a knob that has none.
    private func setDescriptionWithNilPlaceholder(_ controller: iTermStatusBarKnobTextViewController,
                                                  _ description: String) {
        let sent: Void? = (controller as AnyObject).knobTextTest_setDescription?(description, placeholder: nil)
        XCTAssertNotNil(sent, "the controller does not respond to -setDescription:placeholder:")
    }

    private func sizeToFit(_ controller: iTermStatusBarKnobTextViewController) {
        knob(controller).sizeToFit()
    }

    private func setHelpURL(_ controller: iTermStatusBarKnobTextViewController, _ url: URL) {
        knob(controller).setHelp(url)
    }

    private func label(_ controller: iTermStatusBarKnobTextViewController) throws -> NSTextField {
        return try XCTUnwrap(controller.label, "the label outlet is not connected")
    }

    private func textField(_ controller: iTermStatusBarKnobTextViewController) throws -> NSTextField {
        return try XCTUnwrap(controller.textField, "the textField outlet is not connected")
    }

    private func helpButtons(_ controller: NSViewController) -> [NSButton] {
        return controller.view.subviews.compactMap { $0 as? NSButton }
    }

    private func doCommand(_ controller: iTermStatusBarKnobTextViewController, _ selector: Selector) throws -> Bool {
        let control = try textField(controller)
        return try XCTUnwrap((controller as AnyObject).knobTextTest_control?(control,
                                                                           textView: NSTextView(),
                                                                           doCommandBy: selector),
                             "the controller does not respond to -control:textView:doCommandBySelector:")
    }

    private func makeWindow<T: NSWindow>(_ type: T.Type, width: CGFloat) -> T {
        let window = T(contentRect: NSRect(x: 0, y: 0, width: width, height: 100),
                       styleMask: [.titled],
                       backing: .buffered,
                       defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    // Puts the controller's view in a window whose sheet parent is a window
    // that records the sheets ended on it.
    private func showInSheet(_ controller: NSViewController) -> (KnobTextTestParentWindow, KnobTextTestSheetWindow) {
        let parent = makeWindow(KnobTextTestParentWindow.self, width: 600)
        let sheet = makeWindow(KnobTextTestSheetWindow.self, width: 500)
        sheet.fakeSheetParent = parent
        sheet.contentView?.addSubview(controller.view)
        return (parent, sheet)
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
        XCTAssertEqual(encoding(cls, "init"), "@16@0:8")
        XCTAssertEqual(encoding(cls, "initWithInvocationSuggester"), "@16@0:8")
        XCTAssertEqual(encoding(cls, "viewDidLoad"), "v16@0:8")
        XCTAssertEqual(encoding(cls, "value"), "@16@0:8")
        XCTAssertEqual(encoding(cls, "setValue:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "setDescription:placeholder:"), "v32@0:8@16@24")
        XCTAssertEqual(encoding(cls, "controlOffset"), "d16@0:8")
        XCTAssertEqual(encoding(cls, "sizeToFit"), "v16@0:8")
        XCTAssertEqual(encoding(cls, "setHelpURL:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "help:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "control:textView:doCommandBySelector:"), "B40@0:8@16@24:32")
        XCTAssertEqual(encoding(cls, "insertNewline:"), "v24@0:8@16")
        for name in ["label", "textField"] {
            XCTAssertEqual(encoding(cls, name), "@16@0:8", name)
            let parts = try propertyAttributes(cls, name)
            XCTAssertEqual(parts.first, "T@\"NSTextField\"", name)
            XCTAssertTrue(parts.contains("&"), name)
            XCTAssertTrue(parts.contains("N"), name)
            XCTAssertFalse(parts.contains("R"), name)
        }
    }

    // MARK: - The xib

    // The xib names the class as File's Owner, connects the label, the text
    // field and the view, and makes the controller the text field's
    // delegate.
    func testInitLoadsTheXibAndConnectsTheOutlets() throws {
        let controller = makeController()
        XCTAssertEqual(NSStringFromClass(type(of: controller)), unitClassName)
        let view = controller.view
        let label = try label(controller)
        let textField = try textField(controller)
        XCTAssertTrue(label.isDescendant(of: view))
        XCTAssertTrue(textField.isDescendant(of: view))
        XCTAssertTrue(textField.delegate === controller)
        XCTAssertEqual(textField.frame.width, xibTextFieldWidth)
    }

    // Loading the view turns off autoresizing of its subviews. With no
    // invocation suggester the xib's delegate, the controller, stays.
    func testViewDidLoadTurnsOffAutoresizingAndKeepsTheXibsDelegate() throws {
        let controller = loadedController()
        XCTAssertFalse(controller.view.autoresizesSubviews)
        XCTAssertTrue(try textField(controller).delegate === controller)
    }

    // An invocation knob's controller makes a function call suggester, which
    // becomes the text field's delegate when the view loads and passes the
    // delegate calls it does not handle on to the controller.
    func testInvocationSuggesterBecomesTheTextFieldsDelegate() throws {
        let controller = makeInvocationController()
        XCTAssertEqual(NSStringFromClass(type(of: controller)), unitClassName)
        XCTAssertFalse(controller.isViewLoaded)
        _ = controller.view
        XCTAssertFalse(controller.view.autoresizesSubviews)
        let textField = try textField(controller)
        let suggester = try XCTUnwrap(textField.delegate as? iTermFunctionCallTextFieldDelegate)
        XCTAssertTrue(suggester.passthrough as AnyObject? === controller)
        XCTAssertTrue(suggester.functionsOnly)
        XCTAssertEqual(textField.frame.width, xibTextFieldWidth)
    }

    // MARK: - The value

    // The value is the text field's text.
    func testValueIsTheTextFieldsText() throws {
        let controller = loadedController()
        let textField = try textField(controller)
        XCTAssertEqual(value(controller) as? String, "")
        textField.stringValue = "typed"
        XCTAssertEqual(value(controller) as? String, "typed")
    }

    func testSetValueShowsTheString() throws {
        let controller = loadedController()
        setValue(controller, "h:mm")
        XCTAssertEqual(try textField(controller).stringValue, "h:mm")
        XCTAssertEqual(value(controller) as? String, "h:mm")
    }

    // Nil shows as empty text.
    func testSetValueNilShowsEmptyText() throws {
        let controller = loadedController()
        setValue(controller, "something")
        setValue(controller, nil)
        XCTAssertEqual(try textField(controller).stringValue, "")
        XCTAssertEqual(value(controller) as? String, "")
    }

    // A knob's value can be any JSON value a script gave as its default. A
    // value that is not a string is shown as the text field shows any
    // object, and the value read back is that text.
    func testSetValueShowsAnObjectThatIsNotAString() throws {
        let controller = loadedController()
        let textField = try textField(controller)
        let reference = NSTextField()

        setValue(controller, NSNumber(value: 42))
        reference.objectValue = NSNumber(value: 42)
        XCTAssertEqual(textField.stringValue, "42")
        XCTAssertEqual(textField.stringValue, reference.stringValue)
        XCTAssertEqual(value(controller) as? String, "42")

        setValue(controller, NSNull())
        XCTAssertEqual(textField.stringValue, "<null>")
        XCTAssertEqual(value(controller) as? String, "<null>")

        let list: NSArray = ["a", NSNumber(value: 2)]
        setValue(controller, list)
        reference.objectValue = list
        XCTAssertEqual(textField.stringValue, reference.stringValue)
        XCTAssertEqual(textField.stringValue, list.description)
    }

    // Before the view loads there is no text field: the value is nil, and a
    // value set then is not kept, so the loaded field shows the xib's empty
    // text.
    func testValueBeforeLoadingIsNilAndAValueSetThenIsNotKept() throws {
        let controller = makeController()
        XCTAssertNil(value(controller))
        setValue(controller, "early")
        XCTAssertFalse(controller.isViewLoaded)
        XCTAssertNil(value(controller))
        _ = controller.view
        XCTAssertEqual(try textField(controller).stringValue, "")
        XCTAssertEqual(value(controller) as? String, "")
    }

    // MARK: - Layout

    // The description goes in the label and the placeholder in the text
    // field. The label is sized to fit its text at the left edge, the text
    // field keeps its distance from the label and the xib's width, and the
    // view ends at the text field's right edge while keeping its origin and
    // height.
    func testSetDescriptionSetsTheLabelAndThePlaceholderAndLaysOut() throws {
        let controller = loadedController()
        let view = controller.view
        let label = try label(controller)
        let textField = try textField(controller)
        view.setFrameOrigin(NSPoint(x: 10, y: 20))
        let labelToField = textField.frame.minX - label.frame.maxX
        let fieldFrame = textField.frame
        let viewHeight = view.frame.height

        setDescription(controller, "A considerably longer description than the xib's", placeholder: "Format")

        XCTAssertEqual(label.stringValue, "A considerably longer description than the xib's")
        XCTAssertEqual(textField.placeholderString, "Format")
        XCTAssertGreaterThan(label.frame.width, xibLabelWidth)
        XCTAssertEqual(label.frame.minX, 0)
        XCTAssertEqual(textField.frame.minX, label.frame.maxX + labelToField, accuracy: 0.001)
        XCTAssertEqual(textField.frame.minY, fieldFrame.minY)
        XCTAssertEqual(textField.frame.size, fieldFrame.size)
        XCTAssertEqual(view.frame.width, textField.frame.maxX, accuracy: 0.001)
        XCTAssertEqual(view.frame.height, viewHeight)
        XCTAssertEqual(view.frame.origin, NSPoint(x: 10, y: 20))
        XCTAssertEqual(controlOffset(controller), textField.frame.minX)
        XCTAssertTrue(helpButtons(controller).isEmpty)
    }

    // A script's knob may have no placeholder, and the setup controller then
    // passes nil. The text field is left with no placeholder text. (The
    // Objective-C stores nil and a Swift String parameter receives nil as an
    // empty string, so either is accepted.)
    func testSetDescriptionWithANilPlaceholder() throws {
        let controller = loadedController()
        setDescriptionWithNilPlaceholder(controller, "Label:")
        XCTAssertEqual(try label(controller).stringValue, "Label:")
        XCTAssertEqual(try textField(controller).placeholderString ?? "", "")
    }

    // -sizeToFit, which the protocol also declares, moves the label back to
    // the left edge and restores the text field's width as the view loaded
    // it, for text set on the label directly.
    func testSizeToFitMovesTheLabelLeftAndRestoresTheFieldWidth() throws {
        let controller = loadedController()
        let view = controller.view
        let label = try label(controller)
        let textField = try textField(controller)
        let labelToField = textField.frame.minX - label.frame.maxX
        label.setFrameOrigin(NSPoint(x: 30, y: label.frame.minY))
        textField.setFrameSize(NSSize(width: 100, height: textField.frame.height))

        label.stringValue = "X"
        sizeToFit(controller)

        XCTAssertLessThan(label.frame.width, xibLabelWidth)
        XCTAssertEqual(label.frame.minX, 0)
        // The distance is measured before the label moves, so moving the
        // label 30 points to the right made the distance 30 points shorter.
        XCTAssertEqual(textField.frame.minX, label.frame.maxX + labelToField - 30, accuracy: 0.001)
        XCTAssertEqual(textField.frame.width, xibTextFieldWidth)
        XCTAssertEqual(view.frame.width, textField.frame.maxX, accuracy: 0.001)
    }

    func testControlOffsetIsTheTextFieldsLeftEdge() throws {
        let controller = loadedController()
        XCTAssertEqual(controlOffset(controller), try textField(controller).frame.minX)
        // The xib places the text field at x = 169.
        XCTAssertEqual(controlOffset(controller), 169)
    }

    // Before the view loads there is no text field, and the offset is zero.
    func testControlOffsetIsZeroBeforeTheViewLoads() throws {
        let controller = makeController()
        XCTAssertEqual(controlOffset(controller), 0)
        XCTAssertFalse(controller.isViewLoaded)
    }

    // MARK: - The help button

    // The setup controller sets a knob's help URL before it loads the view,
    // as for the clock's date format. That adds a help button, which loads
    // the view; the text field is narrowed by the button's width less four
    // points, and the button goes four points to the right of the field.
    func testHelpURLBeforeLoadingAddsAHelpButtonAndNarrowsTheField() throws {
        let controller = makeController()
        XCTAssertFalse(controller.isViewLoaded)
        setHelpURL(controller, try XCTUnwrap(URL(string: "https://iterm2.com/clock-status-bar-component-help")))
        XCTAssertTrue(controller.isViewLoaded)

        let buttons = helpButtons(controller)
        XCTAssertEqual(buttons.count, 1)
        let button = try XCTUnwrap(buttons.first)
        XCTAssertEqual(button.bezelStyle, .helpButton)
        XCTAssertTrue(button.isBordered)
        XCTAssertEqual(button.title, "")
        XCTAssertTrue(button.target === controller)
        XCTAssertEqual(button.action, NSSelectorFromString("help:"))
        XCTAssertTrue(controller.responds(to: NSSelectorFromString("help:")))
        let buttonWidth = button.frame.width
        XCTAssertGreaterThan(buttonWidth, 4)

        setDescription(controller, "Date Format:", placeholder: "Date Format (Unicode TR 35)")

        let textField = try textField(controller)
        XCTAssertEqual(textField.frame.width, xibTextFieldWidth - (buttonWidth - 4), accuracy: 0.001)
        XCTAssertEqual(button.frame.minX, textField.frame.maxX + 4, accuracy: 0.001)
        XCTAssertEqual(button.frame.minY, -4)
        XCTAssertEqual(button.frame.width, buttonWidth)
        XCTAssertEqual(controller.view.frame.width, button.frame.maxX, accuracy: 0.001)
        XCTAssertEqual(controlOffset(controller), textField.frame.minX)
    }

    // A help URL set after the view loaded adds the button but leaves the
    // text field at the width the view loaded with.
    func testHelpURLAfterLoadingKeepsTheFieldWidth() throws {
        let controller = loadedController()
        setHelpURL(controller, try XCTUnwrap(URL(string: "https://iterm2.com/")))
        setDescription(controller, "Label:", placeholder: "")
        let button = try XCTUnwrap(helpButtons(controller).first)
        let textField = try textField(controller)
        XCTAssertEqual(button.bezelStyle, .helpButton)
        XCTAssertEqual(textField.frame.width, xibTextFieldWidth)
        XCTAssertEqual(button.frame.minX, textField.frame.maxX + 4, accuracy: 0.001)
        XCTAssertEqual(controller.view.frame.width, button.frame.maxX, accuracy: 0.001)
    }

    // MARK: - Key binding commands from the text field

    // Return in the text field reaches the delegate as insertNewline:, which
    // the controller performs: it keeps the field's text as the value from
    // then on and ends the sheet its view is in with OK.
    func testReturnEndsTheSheetWithOKAndKeepsTheText() throws {
        let controller = loadedController()
        let (parent, sheet) = showInSheet(controller)
        let textField = try textField(controller)
        textField.stringValue = "first"

        XCTAssertTrue(try doCommand(controller, #selector(NSResponder.insertNewline(_:))))

        XCTAssertEqual(parent.endedSheets.count, 1)
        XCTAssertTrue(parent.endedSheets.first?.0 === sheet)
        XCTAssertEqual(parent.endedSheets.first?.1, .OK)
        // The text kept on Return is the value even after the field changes.
        textField.stringValue = "second"
        XCTAssertEqual(value(controller) as? String, "first")
        setValue(controller, "third")
        XCTAssertEqual(textField.stringValue, "third")
        XCTAssertEqual(value(controller) as? String, "first")
    }

    // In a window that is not a sheet, Return is still taken by the
    // controller, and the text is kept as the value all the same.
    func testReturnOutsideASheetIsHandledAndKeepsTheText() throws {
        let controller = loadedController()
        let window = makeWindow(KnobTextTestSheetWindow.self, width: 500)
        window.contentView?.addSubview(controller.view)
        XCTAssertNil(window.sheetParent)
        let textField = try textField(controller)
        textField.stringValue = "kept"
        XCTAssertTrue(try doCommand(controller, #selector(NSResponder.insertNewline(_:))))
        textField.stringValue = "changed"
        XCTAssertEqual(value(controller) as? String, "kept")
    }

    // A command the controller does not implement is left to the field
    // editor.
    func testCommandTheControllerDoesNotImplementIsNotHandled() throws {
        let controller = loadedController()
        let (parent, _) = showInSheet(controller)
        let selector = NSSelectorFromString("knobTextTestCommandNobodyImplements:")
        XCTAssertFalse(controller.responds(to: selector))
        XCTAssertFalse(try doCommand(controller, selector))
        XCTAssertTrue(parent.endedSheets.isEmpty)
        let textField = try textField(controller)
        textField.stringValue = "live"
        XCTAssertEqual(value(controller) as? String, "live")
    }
}
