//
//  iTermParameterPanelWindowControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermParameterPanelWindowController, the
//  controller of the sheet that asks for the value of a $$PARAMETER$$ in a
//  profile's command. iTermSessionFactory loads it from
//  iTermParameterPanelWindowController.xib, fills in the parameter's name,
//  runs the sheet modally, and reads the value and whether the user
//  canceled. The nib's Cancel button (tag 0) and OK button (tag 1) both send
//  -parameterPanelEnd:, which records whether the sender's tag was 0 and
//  stops the modal session. The class is found by its runtime name, as nib
//  loading finds it. Nothing is put on screen: the sheet is never shown and
//  no modal session runs; -stopModal is counted instead.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The controller's members, sent by name through AnyObject.
// Each has a Swift name of its own so that no other declaration of the same
// selector makes the lookup ambiguous.
@objc private protocol ParameterPanelSelectors {
    @objc(parameterName) func parameterPanelNameField() -> NSTextField?
    @objc(parameterValue) func parameterPanelValueField() -> NSTextField?
    @objc(parameterPrompt) func parameterPanelPromptField() -> NSTextField?
    @objc(setParameterName:) func setParameterPanelNameField(_ field: NSTextField?)
    @objc(setParameterValue:) func setParameterPanelValueField(_ field: NSTextField?)
    @objc(setParameterPrompt:) func setParameterPanelPromptField(_ field: NSTextField?)
    @objc(canceled) func parameterPanelWasCanceled() -> Bool
    @objc(parameterPanelEnd:) func endParameterPanel(_ sender: Any?)
}

// Takes the place of the application's class while a test runs, so that
// -stopModal is counted instead of acting. It adds no instance variables.
private final class StopModalCounter: iTermApplication {
    static var stopModalCount = 0

    override func stopModal() {
        Self.stopModalCount += 1
    }
}

final class iTermParameterPanelWindowControllerTests: XCTestCase {
    private let unitClassName = "iTermParameterPanelWindowController"

    private func controllerClass() throws -> NSWindowController.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSWindowController.Type)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func propertyAttributes(_ cls: AnyClass, _ name: String) -> [String] {
        guard let property = class_getProperty(cls, name),
              let attributes = property_getAttributes(property) else {
            return []
        }
        return String(cString: attributes).split(separator: ",").map(String.init)
    }

    private func loadedController() throws -> NSWindowController {
        let controller = try controllerClass().init(windowNibName: "iTermParameterPanelWindowController")
        XCTAssertNotNil(controller.window)
        return controller
    }

    private enum Field {
        case name
        case value
        case prompt
    }

    private func field(_ controller: NSWindowController, _ which: Field) -> NSTextField? {
        let object = controller as AnyObject
        switch which {
        case .name:
            return object.parameterPanelNameField?() ?? nil
        case .value:
            return object.parameterPanelValueField?() ?? nil
        case .prompt:
            return object.parameterPanelPromptField?() ?? nil
        }
    }

    private func canceled(_ controller: NSWindowController) -> Bool? {
        return (controller as AnyObject).parameterPanelWasCanceled?()
    }

    // Runs the block with the application's class replaced by
    // StopModalCounter and returns how many times -stopModal was sent.
    private func countingStopModal(_ block: () throws -> Void) rethrows -> Int {
        let app = NSApplication.shared
        guard let originalClass = object_getClass(app) else {
            XCTFail("no class")
            return -1
        }
        StopModalCounter.stopModalCount = 0
        object_setClass(app, StopModalCounter.self)
        defer { object_setClass(app, originalClass) }
        try block()
        return StopModalCounter.stopModalCount
    }

    private func buttons(in view: NSView) -> [NSButton] {
        return ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try controllerClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSWindowController.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try controllerClass()
        for name in ["parameterName", "parameterValue", "parameterPrompt"] {
            XCTAssertEqual(instanceMethodEncoding(cls, name), "@16@0:8", name)
        }
        for name in ["setParameterName:", "setParameterValue:", "setParameterPrompt:"] {
            XCTAssertEqual(instanceMethodEncoding(cls, name), "v24@0:8@16", name)
        }
        XCTAssertEqual(instanceMethodEncoding(cls, "canceled"), "B16@0:8")
        XCTAssertNil(class_getInstanceMethod(cls, NSSelectorFromString("setCanceled:")))
        XCTAssertEqual(instanceMethodEncoding(cls, "parameterPanelEnd:"), "v24@0:8@16")
    }

    func testOutletsAreStrongReadWriteTextFieldProperties() throws {
        let cls: AnyClass = try controllerClass()
        for name in ["parameterName", "parameterValue", "parameterPrompt"] {
            let attributes = propertyAttributes(cls, name)
            XCTAssertEqual(attributes.first, "T@\"NSTextField\"", name)
            XCTAssertTrue(attributes.contains("&"), "\(name) \(attributes)")
            XCTAssertTrue(attributes.contains("N"), "\(name) \(attributes)")
            XCTAssertFalse(attributes.contains("R"), "\(name) \(attributes)")
        }
    }

    func testCanceledIsAReadonlyBoolProperty() throws {
        let cls: AnyClass = try controllerClass()
        let attributes = propertyAttributes(cls, "canceled")
        XCTAssertEqual(attributes.first, "TB")
        XCTAssertTrue(attributes.contains("R"), "\(attributes)")
        XCTAssertTrue(attributes.contains("N"), "\(attributes)")
    }

    // MARK: - State before the nib is loaded

    func testFreshControllerIsNotCanceledAndHasNoFields() throws {
        let controller = try controllerClass().init(window: nil)
        XCTAssertEqual(canceled(controller), false)
        XCTAssertNil(field(controller, .name))
        XCTAssertNil(field(controller, .value))
        XCTAssertNil(field(controller, .prompt))
    }

    func testOutletsKeepWhatWasSet() throws {
        let controller = try controllerClass().init(window: nil)
        let name = NSTextField(labelWithString: "n")
        let value = NSTextField(string: "v")
        let prompt = NSTextField(labelWithString: "p")
        (controller as AnyObject).setParameterPanelNameField?(name)
        (controller as AnyObject).setParameterPanelValueField?(value)
        (controller as AnyObject).setParameterPanelPromptField?(prompt)
        XCTAssertTrue(field(controller, .name) === name)
        XCTAssertTrue(field(controller, .value) === value)
        XCTAssertTrue(field(controller, .prompt) === prompt)
    }

    // MARK: - The nib

    func testTheNibConnectsTheOutletsAndTheWindow() throws {
        let controller = try loadedController()
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window is NSPanel)
        XCTAssertFalse(window.isVisible)
        let name = try XCTUnwrap(field(controller, .name))
        let value = try XCTUnwrap(field(controller, .value))
        let prompt = try XCTUnwrap(field(controller, .prompt))
        XCTAssertEqual(name.stringValue, "Name")
        XCTAssertEqual(prompt.stringValue, "Enter the value for ")
        XCTAssertTrue(value.isEditable)
        for field in [name, value, prompt] {
            XCTAssertTrue(field.window === window)
        }
        XCTAssertTrue(window.initialFirstResponder === value)
    }

    func testTheNibsButtonsSendParameterPanelEndToTheController() throws {
        let controller = try loadedController()
        let contentView = try XCTUnwrap(controller.window?.contentView)
        let found = buttons(in: contentView)
        XCTAssertEqual(Set(found.map { $0.title }), ["Cancel", "OK"])
        for button in found {
            XCTAssertTrue(button.target === controller, button.title)
            XCTAssertEqual(button.action, NSSelectorFromString("parameterPanelEnd:"), button.title)
        }
        XCTAssertEqual(found.first { $0.title == "Cancel" }?.tag, 0)
        XCTAssertEqual(found.first { $0.title == "OK" }?.tag, 1)
    }

    // MARK: - parameterPanelEnd:

    func testCancelButtonCancelsAndStopsTheModalSession() throws {
        let controller = try loadedController()
        let cancel = try XCTUnwrap(buttons(in: try XCTUnwrap(controller.window?.contentView)).first { $0.title == "Cancel" })
        let stops = try countingStopModal {
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(cancel.action), to: cancel.target, from: cancel))
        }
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(canceled(controller), true)
    }

    func testOKButtonDoesNotCancelAndStopsTheModalSession() throws {
        let controller = try loadedController()
        let ok = try XCTUnwrap(buttons(in: try XCTUnwrap(controller.window?.contentView)).first { $0.title == "OK" })
        let stops = try countingStopModal {
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(ok.action), to: ok.target, from: ok))
        }
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(canceled(controller), false)
    }

    // Any nonzero tag means OK, and the latest press decides.
    func testTheLatestSenderDecides() throws {
        let controller = try controllerClass().init(window: nil)
        let zero = NSButton()
        zero.tag = 0
        let seven = NSButton()
        seven.tag = 7
        let negative = NSButton()
        negative.tag = -1
        let stops = countingStopModal {
            (controller as AnyObject).endParameterPanel?(zero)
            XCTAssertEqual(canceled(controller), true)
            (controller as AnyObject).endParameterPanel?(seven)
            XCTAssertEqual(canceled(controller), false)
            (controller as AnyObject).endParameterPanel?(zero)
            XCTAssertEqual(canceled(controller), true)
            (controller as AnyObject).endParameterPanel?(negative)
            XCTAssertEqual(canceled(controller), false)
        }
        XCTAssertEqual(stops, 4)
    }

    // A nil sender has tag 0, so it counts as Cancel.
    func testNilSenderCancels() throws {
        let controller = try controllerClass().init(window: nil)
        let stops = countingStopModal {
            (controller as AnyObject).endParameterPanel?(nil)
        }
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(canceled(controller), true)
    }

    // A menu item's tag is read the same way as a button's.
    func testMenuItemSenderUsesItsTag() throws {
        let controller = try controllerClass().init(window: nil)
        let item = NSMenuItem(title: "x", action: nil, keyEquivalent: "")
        item.tag = 1
        let stops = countingStopModal {
            (controller as AnyObject).endParameterPanel?(item)
        }
        XCTAssertEqual(stops, 1)
        XCTAssertEqual(canceled(controller), false)
    }
}
