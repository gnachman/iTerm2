//
//  iTermStatusBarKnobColorViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermStatusBarKnobColorViewController, the
//  status bar setup's control for a color knob: a label and a color well
//  loaded from iTermStatusBarKnobColorViewController.xib, whose value is a
//  color dictionary (-[NSColor dictionaryValue]) or nil for no color. The
//  tests reach the class by its runtime name and send its selectors through
//  AnyObject optional calls and key-value coding, so they run unchanged
//  against a Swift class with the same runtime name and selectors.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// Swift names for the class's selectors. Nothing conforms to this protocol;
// it exists so that an optional call on AnyObject sends the selector named in
// each @objc attribute.
@objc private protocol iTermStatusBarKnobColorTestSelectors {
    @objc(value)
    func knobColorTest_value() -> NSDictionary?
    @objc(setValue:)
    func knobColorTest_setValue(_ value: NSDictionary?)
    @objc(setDescription:placeholder:)
    func knobColorTest_setDescription(_ description: String, placeholder: String?)
    @objc(controlOffset)
    func knobColorTest_controlOffset() -> CGFloat
    @objc(sizeToFit)
    func knobColorTest_sizeToFit()
    @objc(label)
    func knobColorTest_label() -> NSTextField?
}

final class iTermStatusBarKnobColorViewControllerTests: XCTestCase {
    private let unitClassName = "iTermStatusBarKnobColorViewController"

    private func unitClass() throws -> AnyClass {
        return try XCTUnwrap(NSClassFromString(unitClassName))
    }

    // The controller is made as iTermStatusBarSetupKnobsViewController makes
    // it, with -init, which loads the nib named after the class.
    private func makeController() throws -> NSViewController {
        let cls = try XCTUnwrap(unitClass() as? NSViewController.Type)
        return cls.init()
    }

    private func value(_ controller: NSViewController) throws -> NSDictionary? {
        let result: NSDictionary?? = (controller as AnyObject).knobColorTest_value?()
        return try XCTUnwrap(result, "the controller does not respond to -value")
    }

    private func setValue(_ controller: NSViewController, _ value: NSDictionary?) {
        let sent: Void? = (controller as AnyObject).knobColorTest_setValue?(value)
        XCTAssertNotNil(sent, "the controller does not respond to -setValue:")
    }

    private func controlOffset(_ controller: NSViewController) throws -> CGFloat {
        return try XCTUnwrap((controller as AnyObject).knobColorTest_controlOffset?(),
                             "the controller does not respond to -controlOffset")
    }

    private func setDescription(_ controller: NSViewController, _ description: String, placeholder: String?) {
        let sent: Void? = (controller as AnyObject).knobColorTest_setDescription?(description,
                                                                                  placeholder: placeholder)
        XCTAssertNotNil(sent, "the controller does not respond to -setDescription:placeholder:")
    }

    private func sizeToFit(_ controller: NSViewController) {
        let sent: Void? = (controller as AnyObject).knobColorTest_sizeToFit?()
        XCTAssertNotNil(sent, "the controller does not respond to -sizeToFit")
    }

    private func label(_ controller: NSViewController) throws -> NSTextField {
        let result: NSTextField?? = (controller as AnyObject).knobColorTest_label?()
        let responded = try XCTUnwrap(result, "the controller does not respond to -label")
        return try XCTUnwrap(responded, "the label outlet is not connected")
    }

    // The xib connects the color well to the outlet named "_well".
    private func well(_ controller: NSViewController) throws -> NSView {
        return try XCTUnwrap(controller.value(forKey: "_well") as? NSView)
    }

    private func wellColor(_ controller: NSViewController) throws -> NSColor? {
        return try well(controller).value(forKey: "color") as? NSColor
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

    // The encoding of a method the class implements itself. A method found
    // on the superclass as well, but with the same implementation, is
    // inherited and gives nil.
    private func ownEncoding(_ cls: AnyClass, _ name: String) -> String? {
        let selector = NSSelectorFromString(name)
        guard let method = class_getInstanceMethod(cls, selector) else {
            return nil
        }
        if let superclass = class_getSuperclass(cls),
           let inherited = class_getInstanceMethod(superclass, selector),
           method_getImplementation(inherited) == method_getImplementation(method) {
            return nil
        }
        return encoding(cls, name)
    }

    private func srgbComponents(_ color: NSColor?) -> [CGFloat]? {
        guard let converted = color?.usingColorSpace(.sRGB) else {
            return nil
        }
        return [converted.redComponent, converted.greenComponent, converted.blueComponent, converted.alphaComponent]
    }

    private func assertComponents(_ actual: [CGFloat]?,
                                  _ expected: [CGFloat],
                                  file: StaticString = #filePath,
                                  line: UInt = #line) throws {
        let actual = try XCTUnwrap(actual, file: file, line: line)
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (a, e) in zip(actual, expected) {
            XCTAssertEqual(a, e, accuracy: 0.001, file: file, line: line)
        }
    }

    private func dictionary(red: CGFloat, green: CGFloat, blue: CGFloat) -> NSDictionary {
        return NSColor(srgbRed: red, green: green, blue: blue, alpha: 1).dictionaryValue as NSDictionary
    }

    // MARK: - The runtime interface

    func testClassSuperclassAndProtocol() throws {
        let cls: AnyClass = try unitClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSViewController.self)
        let proto = try XCTUnwrap(NSProtocolFromString("iTermStatusBarKnobViewController"))
        XCTAssertTrue(class_conformsToProtocol(cls, proto))
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try unitClass()
        XCTAssertEqual(encoding(cls, "value"), "@16@0:8")
        XCTAssertEqual(encoding(cls, "setValue:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "setDescription:placeholder:"), "v32@0:8@16@24")
        XCTAssertEqual(encoding(cls, "controlOffset"), "d16@0:8")
        XCTAssertEqual(encoding(cls, "sizeToFit"), "v16@0:8")
        XCTAssertEqual(encoding(cls, "setHelpURL:"), "v24@0:8@16")
        XCTAssertEqual(encoding(cls, "label"), "@16@0:8")
        XCTAssertEqual(encoding(cls, "setLabel:"), "v24@0:8@16")
        XCTAssertEqual(ownEncoding(cls, "viewDidLoad"), "v16@0:8")
    }

    func testLabelIsAStrongNonatomicReadWriteProperty() throws {
        let cls: AnyClass = try unitClass()
        let property = try XCTUnwrap(class_getProperty(cls, "label"))
        let attributes = try XCTUnwrap(property_getAttributes(property))
        let parts = String(cString: attributes).split(separator: ",").map(String.init)
        XCTAssertEqual(parts.first, "T@\"NSTextField\"")
        XCTAssertTrue(parts.contains("&"))
        XCTAssertTrue(parts.contains("N"))
        XCTAssertFalse(parts.contains("R"))
    }

    // MARK: - The xib

    func testInitLoadsTheXibAndConnectsTheOutlets() throws {
        let controller = try makeController()
        let view = controller.view
        let label = try label(controller)
        let well = try well(controller)
        XCTAssertEqual(NSStringFromClass(type(of: well)), "CPKColorWell")
        XCTAssertTrue(label.isDescendant(of: view))
        XCTAssertTrue(well.isDescendant(of: view))
    }

    // The well's color space is checked against a nib default that differs
    // from both color spaces it_defaultColorSpace can return, so the check
    // does not depend on the p3 advanced setting.
    func testViewDidLoadConfiguresTheWellAndTheView() throws {
        let wellClass: AnyObject = try XCTUnwrap(NSClassFromString("CPKColorWell"))
        let savedDefault = wellClass.value(forKey: "defaultColorSpace")
        wellClass.setValue(NSColorSpace.genericGray, forKey: "defaultColorSpace")
        defer {
            wellClass.setValue(savedDefault, forKey: "defaultColorSpace")
        }
        XCTAssertNotEqual(NSColorSpace.it_default(), NSColorSpace.genericGray)
        let controller = try makeController()
        let view = controller.view
        let well = try well(controller)
        XCTAssertFalse(view.autoresizesSubviews)
        XCTAssertEqual(well.value(forKey: "noColorAllowed") as? Bool, true)
        XCTAssertEqual(well.value(forKey: "colorSpace") as? NSColorSpace, NSColorSpace.it_default())
    }

    // MARK: - The value

    // A freshly loaded well shows no color, so the value is nil.
    func testValueIsNilAfterLoadingWithNothingSet() throws {
        let controller = try makeController()
        _ = controller.view
        XCTAssertNil(try wellColor(controller))
        XCTAssertNil(try value(controller))
    }

    // Until the view is loaded there is no well, so the value reads nil even
    // after one was set.
    func testValueIsNilBeforeTheViewLoads() throws {
        let controller = try makeController()
        setValue(controller, dictionary(red: 1, green: 0, blue: 0))
        XCTAssertFalse(controller.isViewLoaded)
        XCTAssertNil(try value(controller))
    }

    // A value set before the view loads is shown once it does.
    func testValueSetBeforeLoadingIsShownAfterLoading() throws {
        let controller = try makeController()
        setValue(controller, dictionary(red: 1, green: 0, blue: 0))
        _ = controller.view
        try assertComponents(srgbComponents(try wellColor(controller)), [1, 0, 0, 1])
        try assertComponents(srgbComponents(try value(controller)?.colorValue()), [1, 0, 0, 1])
    }

    // The value is the dictionary of the well's color, made by
    // -[NSColor dictionaryValue].
    func testValueIsTheDictionaryOfTheWellsColor() throws {
        let controller = try makeController()
        _ = controller.view
        setValue(controller, dictionary(red: 0.25, green: 0.5, blue: 0.75))
        let color = try XCTUnwrap(try wellColor(controller))
        try assertComponents(srgbComponents(color), [0.25, 0.5, 0.75, 1])
        XCTAssertEqual(try value(controller), color.dictionaryValue as NSDictionary)
    }

    func testValueRoundTripsThroughTheWell() throws {
        let controller = try makeController()
        _ = controller.view
        setValue(controller, dictionary(red: 0.25, green: 0.5, blue: 0.75))
        try assertComponents(srgbComponents(try value(controller)?.colorValue()), [0.25, 0.5, 0.75, 1])
    }

    // A color chosen in the well, not through -setValue:, is what -value
    // reports, converted by -[NSColor dictionaryValue]. A device RGB color
    // is in neither of the color spaces dictionaryValue writes, so the test
    // also tells dictionaryValue from dictionaryValuePreservingColorSpace,
    // which would keep the color's own space.
    func testValueFollowsTheWell() throws {
        let controller = try makeController()
        _ = controller.view
        let chosen = NSColor(deviceRed: 0, green: 1, blue: 0, alpha: 1)
        try well(controller).setValue(chosen, forKey: "color")
        XCTAssertEqual(try value(controller), chosen.dictionaryValue as NSDictionary)
        try assertComponents(srgbComponents(try value(controller)?.colorValue()),
                             try XCTUnwrap(srgbComponents(chosen)))
    }

    func testNilValueMeansNoColor() throws {
        let controller = try makeController()
        _ = controller.view
        setValue(controller, dictionary(red: 1, green: 1, blue: 0))
        XCTAssertNotNil(try wellColor(controller))
        setValue(controller, nil)
        XCTAssertNil(try wellColor(controller))
        XCTAssertNil(try value(controller))
    }

    // -[NSDictionary colorValue] makes opaque black of a dictionary with
    // fewer than three entries, so an empty dictionary shows black, not no
    // color.
    func testEmptyDictionaryShowsBlack() throws {
        let controller = try makeController()
        _ = controller.view
        setValue(controller, NSDictionary())
        try assertComponents(srgbComponents(try wellColor(controller)), [0, 0, 0, 1])
        XCTAssertNotNil(try value(controller))
    }

    // MARK: - Layout

    func testControlOffsetIsTheWellsLeftEdge() throws {
        let controller = try makeController()
        _ = controller.view
        XCTAssertEqual(try controlOffset(controller), try well(controller).frame.minX)
        // The xib places the well at x = 81.
        XCTAssertEqual(try controlOffset(controller), 81)
    }

    // Before the view loads there is no well, and the offset is zero.
    func testControlOffsetIsZeroBeforeTheViewLoads() throws {
        let controller = try makeController()
        XCTAssertEqual(try controlOffset(controller), 0)
        XCTAssertFalse(controller.isViewLoaded)
    }

    // The label is sized to fit its text, the well keeps its distance from
    // the label and its own size, and the view ends at the well's right edge
    // while keeping its origin and height.
    func testSetDescriptionSetsTheLabelAndLaysOut() throws {
        let controller = try makeController()
        let view = controller.view
        let label = try label(controller)
        let well = try well(controller)
        view.setFrameOrigin(NSPoint(x: 10, y: 20))
        let margin = well.frame.minX - label.frame.maxX
        let wellSize = well.frame.size
        let wellY = well.frame.minY
        let viewHeight = view.frame.height

        setDescription(controller, "A considerably longer description", placeholder: "ignored")

        XCTAssertEqual(label.stringValue, "A considerably longer description")
        // The xib's label is 77 points wide; the longer text widens it.
        XCTAssertGreaterThan(label.frame.width, 77)
        XCTAssertEqual(well.frame.minX, label.frame.maxX + margin, accuracy: 0.001)
        XCTAssertEqual(well.frame.minY, wellY)
        XCTAssertEqual(well.frame.size, wellSize)
        XCTAssertEqual(view.frame.width, well.frame.maxX, accuracy: 0.001)
        XCTAssertEqual(view.frame.height, viewHeight)
        XCTAssertEqual(view.frame.origin, NSPoint(x: 10, y: 20))
        XCTAssertEqual(try controlOffset(controller), well.frame.minX)
    }

    // The setup controller passes the knob's placeholder, which is nil for
    // the built-in color knobs; it is ignored.
    func testSetDescriptionAcceptsANilPlaceholder() throws {
        let controller = try makeController()
        _ = controller.view
        setDescription(controller, "Text Color:", placeholder: nil)
        XCTAssertEqual(try label(controller).stringValue, "Text Color:")
    }

    // -sizeToFit, which the protocol also declares, lays out the same way
    // for text set on the label directly, and a shorter text narrows it.
    func testSizeToFitFollowsTheLabelsText() throws {
        let controller = try makeController()
        let view = controller.view
        let label = try label(controller)
        let well = try well(controller)
        let margin = well.frame.minX - label.frame.maxX

        label.stringValue = "X"
        sizeToFit(controller)

        XCTAssertLessThan(label.frame.width, 77)
        XCTAssertEqual(well.frame.minX, label.frame.maxX + margin, accuracy: 0.001)
        XCTAssertEqual(view.frame.width, well.frame.maxX, accuracy: 0.001)
    }
}
