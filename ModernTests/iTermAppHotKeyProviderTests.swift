//
//  iTermAppHotKeyProviderTests.swift
//  ModernTests
//
//  Characterization tests for iTermAppHotKeyProvider, the shared object that
//  registers the global hotkey from the Keys settings (Hotkey, HotkeyCode,
//  HotkeyChar and HotkeyModifiers) with iTermHotKeyController. The
//  application delegate creates the shared instance at launch, and the Keys
//  settings send -invalidate after the hotkey changes. The tests call the
//  class by its Swift names, which a Swift class with the same names keeps,
//  and read its runtime description through the Objective-C runtime. Tests
//  that change the hotkey settings save the stored values first and put them
//  back, then invalidate again so that the hotkey the settings describe is
//  registered as before. Each test that enables the hotkey really registers
//  F19 or F18 with all four modifiers as a system-wide Carbon hotkey for a
//  few milliseconds. Every path releases it: the test disables or replaces
//  it, tearDown restores the settings and invalidates, and a crashed test
//  host gives up its registrations when it exits.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

// Reads a shortcut's strings as NSString objects. Going through Swift's
// String would replace a lone UTF-16 surrogate with U+FFFD and hide what the
// shortcut really holds.
@objc private protocol iTermAppHotKeyProviderTestShortcutStrings {
    @objc(characters)
    func appHotKeyProviderTest_characters() -> NSString?

    @objc(charactersIgnoringModifiers)
    func appHotKeyProviderTest_charactersIgnoringModifiers() -> NSString?
}

final class iTermAppHotKeyProviderTests: XCTestCase {
    private let keys = [kPreferenceKeyHotkeyEnabled,
                        kPreferenceKeyHotKeyCode,
                        kPreferenceKeyHotkeyCharacter,
                        kPreferenceKeyHotkeyModifiers]
    private var savedValues: [String: Any] = [:]

    // F19 and F18 with Control, Option, Shift and Command: combinations
    // nobody is likely to have bound, held only while a test runs.
    private let testKeyCode = 80
    private let otherTestKeyCode = 79
    private let testModifierFlags: NSEvent.ModifierFlags = [.control, .option, .shift, .command]

    override func setUp() {
        super.setUp()
        savedValues = [:]
        for key in keys {
            if let value = iTermUserDefaults.userDefaults().object(forKey: key) {
                savedValues[key] = value
            }
        }
    }

    override func tearDown() {
        for key in keys {
            iTermPreferences.setObject(savedValues[key], forKey: key)
        }
        iTermAppHotKeyProvider.sharedInstance().invalidate()
        super.tearDown()
    }

    private func enableHotKey(keyCode: Int, character: Int) {
        iTermPreferences.setBool(true, forKey: kPreferenceKeyHotkeyEnabled)
        iTermPreferences.setInt(Int32(keyCode), forKey: kPreferenceKeyHotKeyCode)
        iTermPreferences.setInt(Int32(character), forKey: kPreferenceKeyHotkeyCharacter)
        iTermPreferences.setInt(Int32(testModifierFlags.rawValue), forKey: kPreferenceKeyHotkeyModifiers)
    }

    private func onlyShortcut() throws -> iTermShortcut {
        let appHotKey = try XCTUnwrap(iTermAppHotKeyProvider.sharedInstance().appHotKey)
        XCTAssertEqual(appHotKey.shortcuts.count, 1)
        return try XCTUnwrap(appHotKey.shortcuts.first)
    }

    private func keyDown(keyCode: Int) throws -> NSEvent {
        return try XCTUnwrap(NSEvent.keyEvent(with: .keyDown,
                                              location: .zero,
                                              modifierFlags: testModifierFlags,
                                              timestamp: 0,
                                              windowNumber: 0,
                                              context: nil,
                                              characters: "a",
                                              charactersIgnoringModifiers: "a",
                                              isARepeat: false,
                                              keyCode: UInt16(keyCode)))
    }

    private func encoding(_ method: Method?) -> String? {
        guard let method, let types = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: types)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermAppHotKeyProvider"))
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    func testSelectorsAndEncodings() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermAppHotKeyProvider"))
        XCTAssertEqual(encoding(class_getClassMethod(cls, NSSelectorFromString("sharedInstance"))), "@16@0:8")
        XCTAssertEqual(encoding(class_getInstanceMethod(cls, NSSelectorFromString("invalidate"))), "v16@0:8")
        XCTAssertEqual(encoding(class_getInstanceMethod(cls, NSSelectorFromString("appHotKey"))), "@16@0:8")
        XCTAssertEqual(encoding(class_getInstanceMethod(cls, NSSelectorFromString("setAppHotKey:"))), "v24@0:8@16")
    }

    // The header declares appHotKey readonly, but the class itself redeclares
    // it readwrite, so the runtime lists a strong, nonatomic, readwrite
    // property with a setter.
    func testAppHotKeyPropertyAttributes() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermAppHotKeyProvider"))
        let property = try XCTUnwrap(class_getProperty(cls, "appHotKey"))
        let attributes = property_getAttributes(property).map { String(cString: $0) } ?? ""
        let parts = attributes.split(separator: ",").map(String.init)
        XCTAssertEqual(parts.first, "T@\"iTermAppHotKey\"")
        XCTAssertTrue(parts.contains("&"), attributes)
        XCTAssertTrue(parts.contains("N"), attributes)
        XCTAssertFalse(parts.contains("R"), attributes)
    }

    // MARK: - The shared instance

    func testSharedInstanceIsOneObjectOfTheClass() throws {
        let first: iTermAppHotKeyProvider = iTermAppHotKeyProvider.sharedInstance()
        let second: iTermAppHotKeyProvider = iTermAppHotKeyProvider.sharedInstance()
        XCTAssertTrue(first === second)
        XCTAssertEqual(NSStringFromClass(type(of: first)), "iTermAppHotKeyProvider")
    }

    // Creating the provider registers the hotkey the settings describe. The
    // application delegate relies on this at launch: it only creates the
    // shared instance and never calls invalidate. Swift cannot call the
    // unavailable init directly, so the second instance is made through the
    // runtime, which sends the class's own -init.
    func testCreatingAProviderRegistersTheStoredHotKey() throws {
        let controller = try XCTUnwrap(iTermHotKeyController.sharedInstance())
        enableHotKey(keyCode: testKeyCode, character: 0x61)
        let providerClass = try XCTUnwrap(NSClassFromString("iTermAppHotKeyProvider") as? NSObject.Type)
        let provider = try XCTUnwrap(providerClass.init() as? iTermAppHotKeyProvider)
        defer {
            // tearDown only invalidates the shared instance, so this one
            // gives up its hotkey here.
            iTermPreferences.setBool(false, forKey: kPreferenceKeyHotkeyEnabled)
            provider.invalidate()
        }
        XCTAssertEqual(try XCTUnwrap(provider.appHotKey).shortcuts.first?.keyCode, UInt(testKeyCode))
        XCTAssertTrue(controller.eventIsHotkey(try keyDown(keyCode: testKeyCode)))
    }

    // MARK: - invalidate

    func testDisabledHotKeyLeavesNoAppHotKey() throws {
        let provider: iTermAppHotKeyProvider = iTermAppHotKeyProvider.sharedInstance()
        enableHotKey(keyCode: testKeyCode, character: 0x61)
        provider.invalidate()
        XCTAssertNotNil(provider.appHotKey)

        iTermPreferences.setBool(false, forKey: kPreferenceKeyHotkeyEnabled)
        provider.invalidate()
        XCTAssertNil(provider.appHotKey)
    }

    func testEnabledHotKeyBuildsOneShortcutFromTheSettings() throws {
        enableHotKey(keyCode: testKeyCode, character: 0x61)
        iTermAppHotKeyProvider.sharedInstance().invalidate()

        let appHotKey = try XCTUnwrap(iTermAppHotKeyProvider.sharedInstance().appHotKey)
        XCTAssertEqual(NSStringFromClass(type(of: appHotKey)), "iTermAppHotKey")
        XCTAssertFalse(appHotKey.hasModifierActivation)
        XCTAssertEqual(appHotKey.modifierActivation, .control)
        let shortcut = try onlyShortcut()
        XCTAssertEqual(shortcut.keyCode, 80)
        XCTAssertTrue(shortcut.hasKeyCode)
        XCTAssertEqual(shortcut.modifiers.rawValue, 0x1E0000)
        XCTAssertEqual(shortcut.characters, "a")
        XCTAssertEqual(shortcut.charactersIgnoringModifiers, "a")
    }

    // The new app hotkey is added to the hotkey controller, which then
    // recognizes a press of its key and becomes its delegate; a disabled
    // hotkey is removed from the controller again.
    func testAppHotKeyIsRegisteredWithTheControllerAndRemovedWhenDisabled() throws {
        let controller = try XCTUnwrap(iTermHotKeyController.sharedInstance())
        let press = try keyDown(keyCode: testKeyCode)
        enableHotKey(keyCode: testKeyCode, character: 0x61)
        iTermAppHotKeyProvider.sharedInstance().invalidate()

        XCTAssertTrue(controller.eventIsHotkey(press))
        let delegate = try XCTUnwrap(iTermAppHotKeyProvider.sharedInstance().appHotKey?.delegate)
        XCTAssertTrue(delegate === controller)

        iTermPreferences.setBool(false, forKey: kPreferenceKeyHotkeyEnabled)
        iTermAppHotKeyProvider.sharedInstance().invalidate()
        XCTAssertFalse(controller.eventIsHotkey(press))
    }

    // The provider is the app hotkey's only long-lived owner: once the
    // hotkey is disabled and the provider lets go of it, nothing else keeps
    // it alive.
    func testDisabledAppHotKeyIsDeallocated() throws {
        weak var released: iTermAppHotKey?
        try autoreleasepool {
            enableHotKey(keyCode: testKeyCode, character: 0x61)
            iTermAppHotKeyProvider.sharedInstance().invalidate()
            released = try XCTUnwrap(iTermAppHotKeyProvider.sharedInstance().appHotKey)

            iTermPreferences.setBool(false, forKey: kPreferenceKeyHotkeyEnabled)
            iTermAppHotKeyProvider.sharedInstance().invalidate()
        }
        XCTAssertNil(released)
    }

    // The key code is read at the full 64-bit width of the shortcut's key code.
    // The app only stores 16-bit key codes, but the setting is a 64-bit number,
    // and a stored value with a bit above the low 32 set keeps that bit in the
    // shortcut instead of losing it.
    func testKeyCodeBitAboveTheLow32BitsIsKept() throws {
        enableHotKey(keyCode: testKeyCode, character: 0x61)
        let storedCode: UInt = (1 << 32) | UInt(bitPattern: testKeyCode)
        iTermPreferences.setObject(NSNumber(value: storedCode), forKey: kPreferenceKeyHotKeyCode)
        iTermAppHotKeyProvider.sharedInstance().invalidate()

        XCTAssertEqual(try onlyShortcut().keyCode, storedCode)
    }

    // A character beyond ASCII becomes the same character in the shortcut.
    func testNonASCIICharacter() throws {
        enableHotKey(keyCode: testKeyCode, character: 0xE9)
        iTermAppHotKeyProvider.sharedInstance().invalidate()

        let shortcut = try onlyShortcut()
        XCTAssertEqual(shortcut.characters, "\u{E9}")
        XCTAssertEqual(shortcut.charactersIgnoringModifiers, "\u{E9}")
    }

    // A zero character becomes a one-character string holding U+0000.
    func testZeroCharacterIsAOneCharacterString() throws {
        enableHotKey(keyCode: testKeyCode, character: 0)
        iTermAppHotKeyProvider.sharedInstance().invalidate()

        let strings = try onlyShortcut() as AnyObject
        let characters = try XCTUnwrap(strings.appHotKeyProviderTest_characters?() ?? nil)
        XCTAssertEqual(characters.length, 1)
        XCTAssertEqual(characters.character(at: 0), 0)
    }

    // The settings store the first UTF-16 code unit of the key's character,
    // which can be half of a surrogate pair. The shortcut keeps that lone
    // code unit as a one-unit string, in both of its strings.
    func testLoneSurrogateCharacterIsKeptAsOneCodeUnit() throws {
        enableHotKey(keyCode: testKeyCode, character: 0xD83D)
        iTermAppHotKeyProvider.sharedInstance().invalidate()

        let strings = try onlyShortcut() as AnyObject
        let characters = try XCTUnwrap(strings.appHotKeyProviderTest_characters?() ?? nil)
        XCTAssertEqual(characters.length, 1)
        XCTAssertEqual(characters.character(at: 0), 0xD83D)
        let ignoringModifiers = try XCTUnwrap(strings.appHotKeyProviderTest_charactersIgnoringModifiers?() ?? nil)
        XCTAssertEqual(ignoringModifiers.length, 1)
        XCTAssertEqual(ignoringModifiers.character(at: 0), 0xD83D)
    }

    // The largest UTF-16 code unit is kept as it is.
    func testLargestCodeUnitCharacter() throws {
        enableHotKey(keyCode: testKeyCode, character: 0xFFFF)
        iTermAppHotKeyProvider.sharedInstance().invalidate()

        let strings = try onlyShortcut() as AnyObject
        let characters = try XCTUnwrap(strings.appHotKeyProviderTest_characters?() ?? nil)
        XCTAssertEqual(characters.length, 1)
        XCTAssertEqual(characters.character(at: 0), 0xFFFF)
    }

    // Each invalidate makes a new app hotkey from the current settings,
    // replaces the old one, and removes the old one from the controller.
    func testInvalidateReplacesTheAppHotKey() throws {
        let controller = try XCTUnwrap(iTermHotKeyController.sharedInstance())
        let provider: iTermAppHotKeyProvider = iTermAppHotKeyProvider.sharedInstance()
        enableHotKey(keyCode: testKeyCode, character: 0x61)
        provider.invalidate()
        let first = try XCTUnwrap(provider.appHotKey)

        iTermPreferences.setInt(Int32(otherTestKeyCode), forKey: kPreferenceKeyHotKeyCode)
        iTermPreferences.setInt(0x63, forKey: kPreferenceKeyHotkeyCharacter)
        provider.invalidate()
        let second = try XCTUnwrap(provider.appHotKey)
        XCTAssertFalse(first === second)
        let shortcut = try onlyShortcut()
        XCTAssertEqual(shortcut.keyCode, UInt(otherTestKeyCode))
        XCTAssertEqual(shortcut.characters, "c")
        XCTAssertFalse(controller.eventIsHotkey(try keyDown(keyCode: testKeyCode)))
        XCTAssertTrue(controller.eventIsHotkey(try keyDown(keyCode: otherTestKeyCode)))
    }
}
