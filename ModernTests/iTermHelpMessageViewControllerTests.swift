//
//  iTermHelpMessageViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermHelpMessageViewController, the view
//  controller of the small popover that shows one line of help, loaded from
//  iTermHelpMessageViewController.xib. The session picker uses it to explain
//  its stop icon. -setMessage: loads the view, puts the message in the
//  nib's text field (connected to the outlet named _textField) and sizes
//  the field to fit. The class is found by its runtime name, as nib loading
//  finds it. Nothing is put on screen.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The controller's one method, sent by name through AnyObject. It has a
// Swift name of its own so that no other declaration of the selector makes
// the lookup ambiguous.
@objc private protocol HelpMessageSelectors {
    @objc(setMessage:) func setHelpMessage(_ message: String)
}

final class iTermHelpMessageViewControllerTests: XCTestCase {
    private let unitClassName = "iTermHelpMessageViewController"
    private let nibName = "iTermHelpMessageViewController"

    private func controllerClass() throws -> NSViewController.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSViewController.Type)
    }

    private func instanceMethodEncoding(_ cls: AnyClass, _ name: String) -> String? {
        guard let method = class_getInstanceMethod(cls, NSSelectorFromString(name)),
              let encoding = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: encoding)
    }

    private func makeController() throws -> NSViewController {
        let cls = try controllerClass()
        return cls.init(nibName: nibName, bundle: Bundle(for: cls))
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        return ((view as? NSTextField).map { [$0] } ?? []) + view.subviews.flatMap { textFields(in: $0) }
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try controllerClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSViewController.self)
    }

    func testSetMessageSelectorAndEncoding() throws {
        let cls: AnyClass = try controllerClass()
        XCTAssertEqual(instanceMethodEncoding(cls, "setMessage:"), "v24@0:8@16")
    }

    // MARK: - The nib

    func testTheNibConnectsTheViewAndTheTextField() throws {
        let controller = try makeController()
        let view = controller.view
        XCTAssertEqual(view.frame.size, NSSize(width: 163, height: 32))
        let fields = textFields(in: view)
        XCTAssertEqual(fields.count, 1)
        let field = try XCTUnwrap(fields.first)
        XCTAssertEqual(field.stringValue, "Label")
        // The outlet is what -setMessage: writes to.
        (controller as AnyObject).setHelpMessage?("connected")
        XCTAssertEqual(field.stringValue, "connected")
    }

    // MARK: - setMessage:

    // The message can be set before anything asked for the view: the view
    // is loaded first.
    func testSetMessageLoadsTheView() throws {
        let controller = try makeController()
        XCTAssertFalse(controller.isViewLoaded)
        (controller as AnyObject).setHelpMessage?("Click the stop icon.")
        XCTAssertTrue(controller.isViewLoaded)
        let field = try XCTUnwrap(textFields(in: controller.view).first)
        XCTAssertEqual(field.stringValue, "Click the stop icon.")
    }

    // The field is sized to fit the new text: its frame is its cell's size
    // rounded up to whole points.
    func testSetMessageSizesTheFieldToFit() throws {
        let controller = try makeController()
        let field = try XCTUnwrap(textFields(in: controller.view).first)
        let short = "Hi"
        let long = "A much longer line of help text than the nib's placeholder label"
        (controller as AnyObject).setHelpMessage?(long)
        let longSize = field.frame.size
        let longCellSize = try XCTUnwrap(field.cell).cellSize
        XCTAssertEqual(longSize.width, ceil(longCellSize.width))
        XCTAssertEqual(longSize.height, ceil(longCellSize.height))
        (controller as AnyObject).setHelpMessage?(short)
        let shortSize = field.frame.size
        let shortCellSize = try XCTUnwrap(field.cell).cellSize
        XCTAssertEqual(shortSize.width, ceil(shortCellSize.width))
        XCTAssertEqual(shortSize.height, ceil(shortCellSize.height))
        XCTAssertLessThan(shortSize.width, longSize.width)
    }

    func testSetMessageKeepsNonASCIIAndEmptyText() throws {
        let controller = try makeController()
        let field = try XCTUnwrap(textFields(in: controller.view).first)
        (controller as AnyObject).setHelpMessage?("日本語 ☃ é")
        XCTAssertEqual(field.stringValue, "日本語 ☃ é")
        (controller as AnyObject).setHelpMessage?("")
        XCTAssertEqual(field.stringValue, "")
    }
}
