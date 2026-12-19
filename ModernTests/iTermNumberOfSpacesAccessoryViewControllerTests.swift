//
//  iTermNumberOfSpacesAccessoryViewControllerTests.swift
//  ModernTests
//
//  Characterization tests for iTermNumberOfSpacesAccessoryViewController, the
//  accessory of the warning shown before pasting text that contains tabs. It
//  is the File's Owner of NumberOfSpacesAccessoryView.xib, which holds a label,
//  an editable text field and a stepper. Loading the view reads the setting
//  kPreferenceKeyPasteWarningNumberOfSpacesPerTab into the field and the
//  stepper; the stepper's action and the field's delegate keep the two and
//  the stored number in step, the delegate clamping typed text to 0...100;
//  -saveToUserDefaults writes the stored number back to the setting; and
//  -remoteInput describes the field to the companion app with a getter and a
//  setter that hold the controller weakly.
//
//  The outlets are read by key-value coding with their nib names, and the
//  stepper's action and the field's delegate are reached through the
//  connections the nib made, so the same tests run against an implementation
//  in either language. Nothing is shown on screen. The setting is written in
//  the test host's own defaults suite and restored after each test.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermNumberOfSpacesAccessoryViewControllerTests: XCTestCase {
    private let key = kPreferenceKeyPasteWarningNumberOfSpacesPerTab
    // What the test host's defaults held for the key before the test, or nil
    // when the key was not set there.
    private var savedValue: Any?

    override func setUp() {
        super.setUp()
        savedValue = persistentValue()
    }

    override func tearDown() {
        // Passing nil removes the key, which restores its default.
        iTermPreferences.setObject(savedValue, forKey: key)
        super.tearDown()
    }

    // MARK: - Helpers

    // Reads the key from the persistent domain only, so that a default value
    // is not mistaken for one that was written.
    private func persistentValue() -> Any? {
        let domain = iTermUserDefaults.customSuiteName() ?? Bundle.main.bundleIdentifier ?? ""
        return iTermUserDefaults.userDefaults().persistentDomain(forName: domain)?[key]
    }

    // Makes a controller with the setting at `setting` and loads its view.
    private func loadedController(setting: Int32) -> iTermNumberOfSpacesAccessoryViewController {
        iTermPreferences.setInt(setting, forKey: key)
        let controller = iTermNumberOfSpacesAccessoryViewController()
        _ = controller.view
        return controller
    }

    private func field(_ controller: NSViewController) throws -> NSTextField {
        return try XCTUnwrap(controller.value(forKey: "_textField") as? NSTextField)
    }

    private func stepper(_ controller: NSViewController) throws -> NSStepper {
        return try XCTUnwrap(controller.value(forKey: "_stepper") as? NSStepper)
    }

    // The nib's label: the one text field in the view that cannot be edited.
    private func labelField(_ controller: NSViewController) throws -> NSTextField {
        let labels = controller.view.subviews.compactMap { $0 as? NSTextField }.filter { !$0.isEditable }
        XCTAssertEqual(labels.count, 1)
        return try XCTUnwrap(labels.first)
    }

    // Puts `text` in the field and tells its delegate, as typing does.
    private func typeText(_ text: String, into field: NSTextField) {
        field.stringValue = text
        field.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification,
                                                           object: field))
    }

    // MARK: - Nib loading

    func testNibLoadsWithItsOwnerOutletsAndConnections() throws {
        let controller = iTermNumberOfSpacesAccessoryViewController()
        XCTAssertEqual(NSStringFromClass(type(of: controller)), "iTermNumberOfSpacesAccessoryViewController")
        XCTAssertEqual(controller.nibName, "NumberOfSpacesAccessoryView")
        XCTAssertTrue(controller.nibBundle === Bundle(for: iTermNumberOfSpacesAccessoryViewController.self))

        let view = controller.view
        let field = try field(controller)
        let stepper = try stepper(controller)
        XCTAssertTrue(field.isEditable)
        XCTAssertTrue(field.isDescendant(of: view))
        XCTAssertTrue(stepper.isDescendant(of: view))
        XCTAssertTrue(field.delegate === controller)
        XCTAssertTrue(controller.responds(to: #selector(NSControlTextEditingDelegate.controlTextDidChange(_:))))
        XCTAssertTrue(stepper.target === controller)
        let action = try XCTUnwrap(stepper.action)
        XCTAssertEqual(NSStringFromSelector(action), "stepperDidChange:")
        XCTAssertTrue(controller.responds(to: action))
        XCTAssertFalse(try labelField(controller).stringValue.isEmpty)
    }

    // The nib is looked up in the bundle of the receiver's class, so a
    // subclass in another bundle (this test bundle) looks in its own. The view
    // is not loaded, since the nib is not in the test bundle.
    func testASubclassLooksForTheNibInItsOwnBundle() {
        let controller = NumberOfSpacesAccessorySubclassForTesting()
        XCTAssertEqual(controller.nibName, "NumberOfSpacesAccessoryView")
        XCTAssertTrue(controller.nibBundle === Bundle(for: NumberOfSpacesAccessorySubclassForTesting.self))
        XCTAssertFalse(controller.nibBundle === Bundle(for: iTermNumberOfSpacesAccessoryViewController.self))
        XCTAssertFalse(controller.isViewLoaded)
    }

    // MARK: - Reading and writing the setting

    func testLoadingTheViewPutsTheSettingInTheFieldAndStepper() throws {
        let controller = loadedController(setting: 7)
        XCTAssertEqual(controller.numberOfSpaces, 7)
        XCTAssertEqual(try field(controller).integerValue, 7)
        XCTAssertEqual(try stepper(controller).integerValue, 7)
    }

    // The setting is taken as it is: a value outside the field's range of
    // 0...100 is not clamped when the view loads.
    func testASettingOutsideTheRangeIsNotClampedWhenTheViewLoads() throws {
        for setting: Int32 in [150, -3] {
            let controller = loadedController(setting: setting)
            XCTAssertEqual(controller.numberOfSpaces, setting)
            XCTAssertEqual(try field(controller).integerValue, numericCast(setting) as Int)
        }
    }

    // Until the view loads, the number is zero, and saving writes zero.
    func testSavingBeforeTheViewLoadsWritesZero() {
        iTermPreferences.setInt(7, forKey: key)
        let controller = iTermNumberOfSpacesAccessoryViewController()
        XCTAssertEqual(controller.numberOfSpaces, 0)
        controller.saveToUserDefaults()
        XCTAssertFalse(controller.isViewLoaded)
        XCTAssertEqual(iTermPreferences.int(forKey: key), 0)
    }

    func testSavingWritesTheCurrentNumber() throws {
        let controller = loadedController(setting: 4)
        let input = try XCTUnwrap(controller.remoteInput())
        input.applyValue("12")
        controller.saveToUserDefaults()
        XCTAssertEqual(iTermPreferences.int(forKey: key), 12)
        XCTAssertEqual(persistentValue() as? NSNumber, NSNumber(value: 12))
    }

    // MARK: - The text field

    func testTextFieldLoadsTheView() throws {
        let controller = iTermNumberOfSpacesAccessoryViewController()
        XCTAssertFalse(controller.isViewLoaded)
        let textField: NSTextField? = controller.textField
        XCTAssertTrue(controller.isViewLoaded)
        XCTAssertNotNil(textField)
        XCTAssertTrue(textField === (try field(controller)))
    }

    // MARK: - The stepper's action

    func testStepperActionPutsItsValueInTheFieldAndTheNumber() throws {
        let controller = loadedController(setting: 4)
        let stepper = try stepper(controller)
        stepper.integerValue = 12
        let action = try XCTUnwrap(stepper.action)
        let app = try XCTUnwrap(NSApp as NSApplication?)
        XCTAssertTrue(app.sendAction(action, to: stepper.target, from: stepper))
        XCTAssertEqual(try field(controller).integerValue, 12)
        XCTAssertEqual(controller.numberOfSpaces, 12)
    }

    // MARK: - Typing in the field

    func testTypingClampsToTheRangeAndUpdatesTheStepperAndTheNumber() throws {
        let controller = loadedController(setting: 4)
        let field = try field(controller)
        let stepper = try stepper(controller)
        let cases: [(typed: String, expected: Int)] = [("7", 7), ("150", 100), ("100", 100), ("101", 100),
                                                       ("0", 0), ("-5", 0), ("abc", 0), ("9", 9)]
        for (typed, expected) in cases {
            typeText(typed, into: field)
            XCTAssertEqual(field.stringValue, "\(expected)", "typed “\(typed)”")
            XCTAssertEqual(stepper.integerValue, expected, "typed “\(typed)”")
            XCTAssertEqual(numericCast(controller.numberOfSpaces) as Int, expected, "typed “\(typed)”")
        }
    }

    // MARK: - The companion app's input

    func testRemoteInputDescribesTheField() throws {
        iTermPreferences.setInt(7, forKey: key)
        let controller = iTermNumberOfSpacesAccessoryViewController()
        let input = try XCTUnwrap(controller.remoteInput())
        XCTAssertTrue(controller.isViewLoaded, "describing the field loads the view")
        XCTAssertEqual(input.identifier, "numberOfSpaces")
        XCTAssertTrue(input.isInteger)
        XCTAssertFalse(input.isSecret)
        XCTAssertEqual(input.minimum, 0)
        XCTAssertEqual(input.maximum, 100)
        XCTAssertEqual(input.label, try labelField(controller).stringValue)
        XCTAssertEqual(input.currentValue(), "7")
    }

    func testRemoteInputSetterUpdatesTheFieldStepperAndNumber() throws {
        let controller = loadedController(setting: 4)
        let input = try XCTUnwrap(controller.remoteInput())
        input.applyValue("9")
        XCTAssertEqual(controller.numberOfSpaces, 9)
        XCTAssertEqual(try field(controller).integerValue, 9)
        XCTAssertEqual(try stepper(controller).integerValue, 9)
        XCTAssertEqual(input.currentValue(), "9")
    }

    // The input's getter and setter hold the controller weakly: once the
    // controller is gone, the getter reads zero and the setter does nothing.
    func testRemoteInputDoesNotKeepTheControllerAlive() throws {
        iTermPreferences.setInt(7, forKey: key)
        weak var weakController: iTermNumberOfSpacesAccessoryViewController?
        var input: iTermWarningRemoteInput?
        autoreleasepool {
            let controller = iTermNumberOfSpacesAccessoryViewController()
            input = controller.remoteInput()
            weakController = controller
        }
        XCTAssertNil(weakController)
        let survivor = try XCTUnwrap(input)
        XCTAssertEqual(survivor.currentValue(), "0")
        survivor.applyValue("5")
        XCTAssertEqual(survivor.currentValue(), "0")
    }
}

// A subclass defined in the test bundle, for the nib bundle test.
private final class NumberOfSpacesAccessorySubclassForTesting: iTermNumberOfSpacesAccessoryViewController {
}
