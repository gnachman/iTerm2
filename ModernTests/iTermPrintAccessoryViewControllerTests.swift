//
//  iTermPrintAccessoryViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermPrintAccessoryViewController, the view
//  controller of the “Black and white” checkbox that a terminal adds to the
//  print panel. It is loaded from iTermPrintAccessoryViewController.xib,
//  whose checkbox is bound to the controller's blackAndWhite property, and it
//  keeps that property in the user default “Print In Black And White”.
//  Loading the view runs -awakeFromNib, which registers YES as the default's
//  default, reads it and assigns it through the setter. The setter writes the
//  default, stores the value and calls the userDidChangeSetting block.
//
//  The class is found by its runtime name, as nib loading finds it, and is
//  driven through key-value coding and selectors sent by name, so the same
//  tests run against an implementation in either language. No print panel is
//  shown and nothing is put on screen.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// The controller's NSPrintPanelAccessorizing methods, sent by name through
// AnyObject. They have Swift names of their own so that no other declaration
// of the selectors makes the lookup ambiguous.
@objc private protocol PrintAccessorySelectors {
    @objc(keyPathsForValuesAffectingPreview) func printAccessoryKeyPathsAffectingPreview() -> Set<String>
    @objc(localizedSummaryItems) func printAccessorySummaryItems() -> [[String: String]]
}

// Records each call of the controller's userDidChangeSetting block, with the
// controller's property and the stored user default as the block saw them.
private final class SettingChangeRecorder {
    struct Call: Equatable {
        var property: Bool?
        var storedDefault: Bool?
    }
    var calls: [Call] = []
}

final class iTermPrintAccessoryViewControllerTests: XCTestCase {
    private let unitClassName = "iTermPrintAccessoryViewController"
    private let nibName = "iTermPrintAccessoryViewController"
    private let defaultsKey = "Print In Black And White"
    private let propertyKey = "blackAndWhite"
    private let blockKey = "userDidChangeSetting"

    // The value of the user default in its persistent domain when the test
    // began, or nil when it was not set there.
    private var savedDefault: Any?

    override func setUp() {
        super.setUp()
        savedDefault = storedDefaultObject()
    }

    override func tearDown() {
        if let savedDefault {
            iTermUserDefaults.userDefaults().set(savedDefault, forKey: defaultsKey)
        } else {
            iTermUserDefaults.userDefaults().removeObject(forKey: defaultsKey)
        }
        super.tearDown()
    }

    // MARK: - Helpers

    // The name of the persistent domain that iTermUserDefaults writes to: the
    // test host's custom suite when it has one, else the app's own domain.
    private func persistentDomainName() -> String {
        return iTermUserDefaults.customSuiteName() ?? Bundle.main.bundleIdentifier ?? ""
    }

    // Reads the key from the persistent domain only, so that a value
    // registered as a default is not mistaken for one that was written.
    private func storedDefaultObject() -> Any? {
        return iTermUserDefaults.userDefaults().persistentDomain(forName: persistentDomainName())?[defaultsKey]
    }

    private func storedDefault() -> Bool? {
        return (storedDefaultObject() as? NSNumber)?.boolValue
    }

    private func controllerClass() throws -> NSViewController.Type {
        return try XCTUnwrap(NSClassFromString(unitClassName) as? NSViewController.Type)
    }

    private func makeController() throws -> NSViewController {
        let cls = try controllerClass()
        return cls.init(nibName: nibName, bundle: Bundle(for: cls))
    }

    private func property(_ controller: NSViewController) -> Bool? {
        return (controller.value(forKey: propertyKey) as? NSNumber)?.boolValue
    }

    // Installs a block that records each call, with what the block could see
    // of the controller and the user default at that moment.
    private func installRecorder(on controller: NSViewController) -> SettingChangeRecorder {
        let recorder = SettingChangeRecorder()
        let block: @convention(block) () -> Void = { [weak controller, weak self] in
            guard let self else {
                return
            }
            recorder.calls.append(.init(property: controller.flatMap { self.property($0) },
                                        storedDefault: self.storedDefault()))
        }
        controller.setValue(unsafeBitCast(block, to: AnyObject.self), forKey: blockKey)
        return recorder
    }

    private func buttons(in view: NSView) -> [NSButton] {
        return ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap { buttons(in: $0) }
    }

    private func checkbox(_ controller: NSViewController) throws -> NSButton {
        let found = buttons(in: controller.view)
        XCTAssertEqual(found.count, 1)
        return try XCTUnwrap(found.first)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try controllerClass()
        XCTAssertTrue(class_getSuperclass(cls) === NSViewController.self)
    }

    // The print panel's accessory API is declared in terms of the
    // NSPrintPanelAccessorizing protocol, so the class must declare
    // conformance to it.
    func testConformsToPrintPanelAccessorizing() throws {
        let cls: AnyClass = try controllerClass()
        let proto = try XCTUnwrap(NSProtocolFromString("NSPrintPanelAccessorizing"))
        XCTAssertTrue(class_conformsToProtocol(cls, proto))
    }

    // MARK: - Loading the view

    // With the key unset, the default of YES that loading the view registers
    // is used, and loading the view writes it to the persistent domain
    // through the setter. The registration domain is shared by the whole
    // process and an earlier load has usually registered the key already, so
    // the key alone is removed from it for the duration of the test, to show
    // that loading the view registers it again.
    func testKeyAbsentLoadsYesAndWritesItBack() throws {
        let defaults = iTermUserDefaults.userDefaults()
        let registrationDomain = UserDefaults.registrationDomain
        let savedRegistrations = defaults.volatileDomain(forName: registrationDomain)
        var registrationsWithoutKey = savedRegistrations
        registrationsWithoutKey.removeValue(forKey: defaultsKey)
        defaults.removeVolatileDomain(forName: registrationDomain)
        defaults.setVolatileDomain(registrationsWithoutKey, forName: registrationDomain)
        defer {
            defaults.removeVolatileDomain(forName: registrationDomain)
            defaults.setVolatileDomain(savedRegistrations, forName: registrationDomain)
        }
        defaults.removeObject(forKey: defaultsKey)
        XCTAssertNil(defaults.object(forKey: defaultsKey))
        XCTAssertNil(storedDefault())
        let controller = try makeController()
        _ = controller.view
        XCTAssertEqual(property(controller), true)
        XCTAssertEqual(storedDefault(), true)
        XCTAssertEqual(try checkbox(controller).state, .on)
    }

    func testKeyNoLoadsNo() throws {
        iTermUserDefaults.userDefaults().set(false, forKey: defaultsKey)
        let controller = try makeController()
        _ = controller.view
        XCTAssertEqual(property(controller), false)
        XCTAssertEqual(storedDefault(), false)
        XCTAssertEqual(try checkbox(controller).state, .off)
    }

    // The checkbox's binding reads the property before -awakeFromNib runs,
    // when it is still NO. The checkbox shows YES only because -awakeFromNib
    // assigns the property through its setter, which notifies the binding.
    func testKeyYesLoadsYesAndTurnsTheCheckboxOn() throws {
        iTermUserDefaults.userDefaults().set(true, forKey: defaultsKey)
        let controller = try makeController()
        _ = controller.view
        XCTAssertEqual(property(controller), true)
        XCTAssertEqual(storedDefault(), true)
        XCTAssertEqual(try checkbox(controller).state, .on)
    }

    // A block set before the view loads is called once by -awakeFromNib,
    // after the property and the default hold the loaded value.
    func testBlockSetBeforeLoadIsCalledOnceDuringLoad() throws {
        iTermUserDefaults.userDefaults().set(true, forKey: defaultsKey)
        let controller = try makeController()
        let recorder = installRecorder(on: controller)
        XCTAssertEqual(recorder.calls.count, 0)
        _ = controller.view
        XCTAssertEqual(recorder.calls, [.init(property: true, storedDefault: true)])
    }

    // MARK: - Setting the property

    // Each set writes the default, stores the value and calls the block
    // once, even when the value does not change. Inside the block the
    // property and the default already hold the new value.
    func testEachSetWritesTheDefaultAndCallsTheBlockOnce() throws {
        iTermUserDefaults.userDefaults().set(true, forKey: defaultsKey)
        let controller = try makeController()
        _ = controller.view
        let recorder = installRecorder(on: controller)

        controller.setValue(false, forKey: propertyKey)
        XCTAssertEqual(property(controller), false)
        XCTAssertEqual(storedDefault(), false)
        XCTAssertEqual(recorder.calls, [.init(property: false, storedDefault: false)])

        controller.setValue(false, forKey: propertyKey)
        XCTAssertEqual(recorder.calls, [.init(property: false, storedDefault: false),
                                        .init(property: false, storedDefault: false)])

        controller.setValue(true, forKey: propertyKey)
        XCTAssertEqual(property(controller), true)
        XCTAssertEqual(storedDefault(), true)
        XCTAssertEqual(recorder.calls, [.init(property: false, storedDefault: false),
                                        .init(property: false, storedDefault: false),
                                        .init(property: true, storedDefault: true)])
    }

    // With no block, setting the property still writes the default and the
    // value. Setting the block back to nil after one was set also works.
    func testSetWithoutABlock() throws {
        iTermUserDefaults.userDefaults().set(true, forKey: defaultsKey)
        let controller = try makeController()
        _ = controller.view
        controller.setValue(false, forKey: propertyKey)
        XCTAssertEqual(property(controller), false)
        XCTAssertEqual(storedDefault(), false)

        let recorder = installRecorder(on: controller)
        controller.setValue(nil, forKey: blockKey)
        XCTAssertNil(controller.value(forKey: blockKey))
        controller.setValue(true, forKey: propertyKey)
        XCTAssertEqual(property(controller), true)
        XCTAssertEqual(storedDefault(), true)
        XCTAssertEqual(recorder.calls.count, 0)
    }

    // The checkbox follows the property through its binding.
    func testCheckboxFollowsTheProperty() throws {
        iTermUserDefaults.userDefaults().set(true, forKey: defaultsKey)
        let controller = try makeController()
        let box = try checkbox(controller)
        XCTAssertEqual(box.state, .on)
        controller.setValue(false, forKey: propertyKey)
        XCTAssertEqual(box.state, .off)
        controller.setValue(true, forKey: propertyKey)
        XCTAssertEqual(box.state, .on)
    }

    // Clicking the checkbox sets the property through the binding, which
    // writes the default and calls the block.
    func testClickingTheCheckboxSetsThePropertyAndTheDefault() throws {
        iTermUserDefaults.userDefaults().set(true, forKey: defaultsKey)
        let controller = try makeController()
        let box = try checkbox(controller)
        let recorder = installRecorder(on: controller)
        box.performClick(nil)
        XCTAssertEqual(box.state, .off)
        XCTAssertEqual(property(controller), false)
        XCTAssertEqual(storedDefault(), false)
        XCTAssertEqual(recorder.calls, [.init(property: false, storedDefault: false)])

        box.performClick(nil)
        XCTAssertEqual(box.state, .on)
        XCTAssertEqual(property(controller), true)
        XCTAssertEqual(storedDefault(), true)
        XCTAssertEqual(recorder.calls.last, .init(property: true, storedDefault: true))
        XCTAssertEqual(recorder.calls.count, 2)
    }

    // MARK: - NSPrintPanelAccessorizing

    // The print panel observes these key paths on the accessory to know when
    // to redraw its preview.
    func testKeyPathsForValuesAffectingPreview() throws {
        let controller = try makeController()
        let keyPaths = (controller as AnyObject).printAccessoryKeyPathsAffectingPreview?()
        XCTAssertEqual(keyPaths, ["blackAndWhite"])
    }

    // The summary is shown as it is, without localization.
    func testLocalizedSummaryItems() throws {
        let controller = try makeController()
        let items = (controller as AnyObject).printAccessorySummaryItems?()
        XCTAssertEqual(items, [[NSPrintPanel.AccessorySummaryKey.itemName.rawValue: "blackAndWhite",
                                NSPrintPanel.AccessorySummaryKey.itemDescription.rawValue:
                                    "Should the document print only in black and white?"]])
    }

    // MARK: - Lifetime

    // A loaded controller is freed with its last owner, and so is its block
    // and what the block captured.
    func testControllerAndItsBlockAreFreedWithTheLastOwner() throws {
        iTermUserDefaults.userDefaults().set(true, forKey: defaultsKey)
        weak var weakController: NSViewController?
        weak var weakCaptured: NSObject?
        try autoreleasepool {
            let controller = try makeController()
            let captured = NSObject()
            let block: @convention(block) () -> Void = {
                _ = captured.hash
            }
            controller.setValue(unsafeBitCast(block, to: AnyObject.self), forKey: blockKey)
            _ = controller.view
            weakController = controller
            weakCaptured = captured
        }
        XCTAssertNil(weakController)
        XCTAssertNil(weakCaptured)
    }
}
