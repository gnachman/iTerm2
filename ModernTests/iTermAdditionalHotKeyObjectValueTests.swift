//
//  iTermAdditionalHotKeyObjectValueTests.swift
//  ModernTests
//
//  Characterization tests for iTermAdditionalHotKeyObjectValue, the object behind one row of the
//  table of additional hotkeys in a hotkey window's settings. It pairs the row's shortcut with the
//  hotkeys that other profiles use and says whether the shortcut is one of those.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermAdditionalHotKeyObjectValueTests: XCTestCase {
    private final class Subclass: iTermAdditionalHotKeyObjectValue {}

    private func makeShortcut(keyCode: UInt = 17,
                              modifiers: NSEvent.ModifierFlags = [.control, .option],
                              characters: String = "t") -> iTermShortcut {
        guard let shortcut = iTermShortcut(keyCode: keyCode,
                                           hasKeyCode: true,
                                           modifiers: modifiers,
                                           characters: characters,
                                           charactersIgnoringModifiers: characters) else {
            it_fatalError("The shortcut's initializer never returns nil")
        }
        return shortcut
    }

    /// The descriptor of a shortcut made for this call, so it can be equal to another shortcut's
    /// descriptor but is never the same object.
    private func makeDescriptor(keyCode: UInt = 17,
                                modifiers: NSEvent.ModifierFlags = [.control, .option]) throws -> NSDictionary {
        let shortcut = makeShortcut(keyCode: keyCode, modifiers: modifiers)
        return try XCTUnwrap(shortcut.descriptor) as NSDictionary
    }

    /// Sends the factory message by its Objective-C selector, as the settings window does. Either
    /// argument may be nil.
    private func makeObjectValue(
        _ receiver: AnyClass = iTermAdditionalHotKeyObjectValue.self,
        shortcut: iTermShortcut?,
        descriptors: NSArray?
    ) throws -> iTermAdditionalHotKeyObjectValue {
        let selector = NSSelectorFromString("objectValueWithShortcut:inUseDescriptors:")
        let result = (receiver as AnyObject).perform?(selector, with: shortcut, with: descriptors)
        return try XCTUnwrap(result?.takeUnretainedValue() as? iTermAdditionalHotKeyObjectValue)
    }

    // MARK: - Factory

    // The table's cell view changes the shortcut in place when a key is pressed, so the object
    // has to hold the window controller's own shortcut and not a copy of it.
    func testFactoryKeepsTheShortcutItIsGiven() throws {
        let shortcut = makeShortcut()
        let objectValue = try makeObjectValue(shortcut: shortcut, descriptors: nil)
        XCTAssertTrue(objectValue.shortcut === shortcut)
    }

    func testFactoryKeepsTheDescriptorsItIsGiven() throws {
        let descriptors = NSMutableArray(object: try makeDescriptor())
        let objectValue = try makeObjectValue(shortcut: nil, descriptors: descriptors)
        XCTAssertTrue(objectValue.value(forKey: "descriptorsInUseByOtherProfiles") as AnyObject === descriptors)
    }

    func testFactoryAcceptsNil() throws {
        let objectValue = try makeObjectValue(shortcut: nil, descriptors: nil)
        XCTAssertNil(objectValue.shortcut)
        XCTAssertNil(objectValue.descriptorsInUseByOtherProfiles)
    }

    func testFactorySentToASubclassMakesTheBaseClass() throws {
        let objectValue = try makeObjectValue(Subclass.self, shortcut: nil, descriptors: nil)
        XCTAssertTrue(type(of: objectValue) == iTermAdditionalHotKeyObjectValue.self,
                      "Got \(type(of: objectValue))")
    }

    func testPlainInitializerMakesAnEmptyObject() {
        let objectValue = iTermAdditionalHotKeyObjectValue()
        XCTAssertNil(objectValue.shortcut)
        XCTAssertNil(objectValue.descriptorsInUseByOtherProfiles)
        XCTAssertFalse(objectValue.isDuplicate)
    }

    // MARK: - isDuplicate

    func testDuplicateWhenAnEqualDescriptorIsAnywhereInTheList() throws {
        let descriptors: NSArray = [try makeDescriptor(keyCode: 1), try makeDescriptor()]
        XCTAssertTrue(try makeObjectValue(shortcut: makeShortcut(), descriptors: descriptors).isDuplicate)
    }

    func testNotDuplicateWhenKeyCodeOrModifiersDiffer() throws {
        let descriptors: NSArray = [try makeDescriptor(keyCode: 1), try makeDescriptor(modifiers: [.command])]
        XCTAssertFalse(try makeObjectValue(shortcut: makeShortcut(), descriptors: descriptors).isDuplicate)
    }

    func testNotDuplicateWithoutDescriptors() throws {
        XCTAssertFalse(try makeObjectValue(shortcut: makeShortcut(), descriptors: nil).isDuplicate)
        XCTAssertFalse(try makeObjectValue(shortcut: makeShortcut(), descriptors: []).isDuplicate)
    }

    func testNotDuplicateWithoutAShortcut() throws {
        XCTAssertFalse(try makeObjectValue(shortcut: nil, descriptors: [try makeDescriptor()]).isDuplicate)
    }

    // A row that was just added has an empty shortcut. It has no descriptor, so it is no
    // duplicate even of a descriptor with the same key code and modifiers.
    func testNotDuplicateWhileTheShortcutIsEmpty() throws {
        let empty = iTermShortcut()
        XCTAssertNil(empty.descriptor)
        let descriptors: NSArray = [try makeDescriptor(keyCode: empty.keyCode, modifiers: empty.modifiers)]
        XCTAssertFalse(try makeObjectValue(shortcut: empty, descriptors: descriptors).isDuplicate)
    }

    func testDuplicateFollowsAChangeMadeInsideTheShortcut() throws {
        let shortcut = makeShortcut(keyCode: 1)
        let objectValue = try makeObjectValue(shortcut: shortcut, descriptors: [try makeDescriptor()])
        XCTAssertFalse(objectValue.isDuplicate)
        shortcut.keyCode = 17
        XCTAssertTrue(objectValue.isDuplicate)
        shortcut.keyCode = 1
        XCTAssertFalse(objectValue.isDuplicate)
    }

    // MARK: - Setters

    func testReplacingTheShortcut() throws {
        let objectValue = try makeObjectValue(shortcut: makeShortcut(keyCode: 1), descriptors: [try makeDescriptor()])
        let replacement = makeShortcut()
        objectValue.shortcut = replacement
        XCTAssertTrue(objectValue.shortcut === replacement)
        XCTAssertTrue(objectValue.isDuplicate)
        objectValue.shortcut = nil
        XCTAssertNil(objectValue.shortcut)
        XCTAssertFalse(objectValue.isDuplicate)
    }

    func testReplacingTheDescriptors() throws {
        let objectValue = try makeObjectValue(shortcut: makeShortcut(),
                                              descriptors: [try makeDescriptor(keyCode: 1)])
        objectValue.setValue([try makeDescriptor()] as NSArray, forKey: "descriptorsInUseByOtherProfiles")
        XCTAssertTrue(objectValue.isDuplicate)
        objectValue.descriptorsInUseByOtherProfiles = nil
        XCTAssertNil(objectValue.descriptorsInUseByOtherProfiles)
        XCTAssertFalse(objectValue.isDuplicate)
    }

    // MARK: - Ownership

    func testOwnsItsShortcutAndDescriptorsUntilItGoesAway() throws {
        weak var weakShortcut: iTermShortcut?
        weak var weakDescriptors: NSArray?
        weak var weakObjectValue: iTermAdditionalHotKeyObjectValue?
        var objectValue: iTermAdditionalHotKeyObjectValue?
        try autoreleasepool {
            let shortcut = makeShortcut()
            let descriptors = NSMutableArray(object: try makeDescriptor())
            weakShortcut = shortcut
            weakDescriptors = descriptors
            objectValue = try makeObjectValue(shortcut: shortcut, descriptors: descriptors)
            weakObjectValue = objectValue
        }
        XCTAssertNotNil(objectValue)
        XCTAssertNotNil(weakShortcut)
        XCTAssertNotNil(weakDescriptors)
        autoreleasepool {
            objectValue = nil
        }
        XCTAssertNil(weakObjectValue)
        XCTAssertNil(weakShortcut)
        XCTAssertNil(weakDescriptors)
    }

    // MARK: - In the settings window

    private func value(_ key: String, of object: NSObject) throws -> AnyObject {
        return try XCTUnwrap(object.value(forKey: key)) as AnyObject
    }

    // Loads the real nib and lets its table ask the window controller for the rows. The table
    // passes the object to the cell view, which shows a warning for a shortcut that another
    // profile uses and, when a key is pressed, changes the window controller's shortcut in place.
    func testTableRowWarnsAboutADuplicateAndRecordsAKeyPress() throws {
        let controller = iTermHotkeyPreferencesWindowController()
        XCTAssertNotNil(controller.window)
        controller.setValue([try makeDescriptor()] as NSArray, forKey: "descriptorsInUseByOtherProfiles")
        let duplicate = makeShortcut()
        let unique = makeShortcut(keyCode: 1)
        controller.setValue(NSMutableArray(array: [duplicate, unique]), forKey: "_mutableShortcuts")
        let tableView = try XCTUnwrap(try value("_tableView", of: controller) as? NSTableView)
        tableView.reloadData()
        XCTAssertEqual(tableView.numberOfRows, 2)

        func cell(_ row: Int) throws -> NSTableCellView {
            return try XCTUnwrap(tableView.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)
        }
        func warningIsHidden(_ row: Int) throws -> Bool {
            return try XCTUnwrap(try value("_duplicateWarning", of: try cell(row)) as? NSView).isHidden
        }
        let first = try XCTUnwrap(try cell(0).objectValue as? iTermAdditionalHotKeyObjectValue)
        XCTAssertTrue(first.shortcut === duplicate)
        XCTAssertFalse(try warningIsHidden(0))
        XCTAssertTrue(try warningIsHidden(1))

        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .option],
                                                   timestamp: 0, windowNumber: 0, context: nil,
                                                   characters: "t", charactersIgnoringModifiers: "t",
                                                   isARepeat: false, keyCode: 17))
        let secondCell = try cell(1)
        let delegate = try XCTUnwrap(secondCell as? iTermShortcutInputViewDelegate)
        let input = try XCTUnwrap(try value("_shortcut", of: secondCell) as? iTermShortcutInputView)
        delegate.shortcutInputView(input, didReceiveKeyPress: event)
        XCTAssertEqual(unique.keyCode, 17)
        XCTAssertFalse(try warningIsHidden(1))
    }
}
