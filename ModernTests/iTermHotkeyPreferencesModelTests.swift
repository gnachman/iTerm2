//
//  iTermHotkeyPreferencesModelTests.swift
//  ModernTests
//
//  Characterization tests for iTermHotkeyPreferencesModel, the values the
//  hotkey window panel edits. The settings fill one from a profile's hotkey
//  settings, and its dictionaryValue is written back into the profile, so the
//  dictionary's keys, value types and number types are stored state; the
//  tests pin them against literals. The tests use the class's Swift names, so
//  they compile and run unchanged against a Swift class with the same
//  interface.
//

import XCTest
import ObjectiveC
@testable import iTerm2SharedARC

final class iTermHotkeyPreferencesModelTests: XCTestCase {
    private func shortcut(keyCode: UInt,
                          modifiers: UInt = 0,
                          characters: String? = nil,
                          charactersIgnoringModifiers: String? = nil) -> iTermShortcut {
        return iTermShortcut(keyCode: keyCode,
                             hasKeyCode: true,
                             modifiers: NSEvent.ModifierFlags(rawValue: modifiers),
                             characters: characters,
                             charactersIgnoringModifiers: charactersIgnoringModifiers)
    }

    private func attributes(_ name: String) throws -> [String] {
        let property = try XCTUnwrap(class_getProperty(iTermHotkeyPreferencesModel.self, name), name)
        let attributes = try XCTUnwrap(property_getAttributes(property), name)
        return String(cString: attributes).split(separator: ",").map(String.init)
    }

    private func encoding(_ name: String) -> String? {
        guard let method = class_getInstanceMethod(iTermHotkeyPreferencesModel.self, NSSelectorFromString(name)),
              let types = method_getTypeEncoding(method) else {
            return nil
        }
        return String(cString: types)
    }

    private func dictionary(of model: iTermHotkeyPreferencesModel) -> NSDictionary {
        let value: [String: Any] = model.dictionaryValue
        return NSDictionary(dictionary: value)
    }

    // MARK: - The runtime interface

    func testClassIsFoundByItsRuntimeNameWithItsSuperclass() throws {
        let cls: AnyClass = try XCTUnwrap(NSClassFromString("iTermHotkeyPreferencesModel"))
        XCTAssertTrue(cls === iTermHotkeyPreferencesModel.self)
        XCTAssertTrue(class_getSuperclass(cls) === NSObject.self)
    }

    func testSelectorsAndEncodings() {
#if arch(arm64)
        let bool = "B"
#else
        let bool = "c"
#endif
        for name in ["hasModifierActivation", "autoHide", "showAutoHiddenWindowOnAppActivation", "animate", "floats"] {
            XCTAssertEqual(encoding(name), "\(bool)16@0:8", name)
            let setter = "set" + name.prefix(1).uppercased() + name.dropFirst() + ":"
            XCTAssertEqual(encoding(setter), "v20@0:8\(bool)16", setter)
        }
        XCTAssertEqual(encoding("modifierActivation"), "Q16@0:8")
        XCTAssertEqual(encoding("setModifierActivation:"), "v24@0:8Q16")
        XCTAssertEqual(encoding("dockPreference"), "Q16@0:8")
        XCTAssertEqual(encoding("setDockPreference:"), "v24@0:8Q16")
        for name in ["primaryShortcut", "alternateShortcuts", "alternateShortcutDictionaries", "dictionaryValue"] {
            XCTAssertEqual(encoding(name), "@16@0:8", name)
        }
        for name in ["setPrimaryShortcut:", "setAlternateShortcuts:", "setAlternateShortcutDictionaries:"] {
            XCTAssertEqual(encoding(name), "v24@0:8@16", name)
        }
        XCTAssertEqual(encoding("hotKeyAssigned"), "\(bool)16@0:8")
        XCTAssertNil(encoding("setHotKeyAssigned:"))
        XCTAssertNil(encoding("setDictionaryValue:"))
    }

    // The property list as the runtime reports it: the declared types, the
    // primary shortcut held strongly, the two array properties copied, the
    // two computed ones read-only, and every property nonatomic.
    func testPropertyAttributes() throws {
        XCTAssertEqual(try attributes("primaryShortcut").first, "T@\"iTermShortcut\"")
        XCTAssertTrue(try attributes("primaryShortcut").contains("&"))
        XCTAssertEqual(try attributes("alternateShortcuts").first, "T@\"NSArray\"")
        // A Swift array property is exposed to Objective-C as copy, so an
        // array a caller sets is copied, and changing that array later does
        // not change the model. The shortcut objects inside it are still
        // shared, as testShortcutsAreKeptNotCopied checks.
        XCTAssertTrue(try attributes("alternateShortcuts").contains("C"))
        XCTAssertFalse(try attributes("alternateShortcuts").contains("&"))
        XCTAssertEqual(try attributes("alternateShortcutDictionaries").first, "T@\"NSArray\"")
        XCTAssertFalse(try attributes("alternateShortcutDictionaries").contains("R"))
        XCTAssertTrue(try attributes("alternateShortcutDictionaries").contains("C"))
        XCTAssertTrue(try attributes("hotKeyAssigned").contains("R"))
        XCTAssertEqual(try attributes("dictionaryValue").first, "T@\"NSDictionary\"")
        XCTAssertTrue(try attributes("dictionaryValue").contains("R"))
        for name in ["primaryShortcut", "hasModifierActivation", "modifierActivation", "autoHide",
                     "showAutoHiddenWindowOnAppActivation", "animate", "floats", "alternateShortcuts",
                     "alternateShortcutDictionaries", "dockPreference", "hotKeyAssigned", "dictionaryValue"] {
            XCTAssertTrue(try attributes(name).contains("N"), name)
        }
    }

    // MARK: - Initial values

    func testInitialValues() {
        let model = iTermHotkeyPreferencesModel()
        XCTAssertTrue(model.autoHide)
        XCTAssertTrue(model.animate)
        XCTAssertFalse(model.hasModifierActivation)
        XCTAssertFalse(model.showAutoHiddenWindowOnAppActivation)
        XCTAssertFalse(model.floats)
        XCTAssertEqual(model.modifierActivation, .control)
        XCTAssertEqual(model.dockPreference, .doNotShow)
        XCTAssertNil(model.primaryShortcut)
        XCTAssertNil(model.alternateShortcuts)
        XCTAssertNil(model.alternateShortcutDictionaries)
        XCTAssertFalse(model.hotKeyAssigned)
    }

    // MARK: - Stored shortcuts

    // The panel and the shortcut input views share the shortcut objects, so
    // the model keeps the very objects it is given rather than copies.
    func testShortcutsAreKeptNotCopied() throws {
        let model = iTermHotkeyPreferencesModel()
        let primary = shortcut(keyCode: 49, characters: " ", charactersIgnoringModifiers: " ")
        model.primaryShortcut = primary
        XCTAssertTrue(model.primaryShortcut === primary)

        let first = shortcut(keyCode: 3, characters: "f", charactersIgnoringModifiers: "f")
        let second = shortcut(keyCode: 0)
        model.alternateShortcuts = [first, second]
        let alternates = try XCTUnwrap(model.alternateShortcuts)
        XCTAssertEqual(alternates.count, 2)
        XCTAssertTrue(alternates[0] === first)
        XCTAssertTrue(alternates[1] === second)
    }

    // MARK: - Lifetimes

    // The model holds its shortcuts strongly for as long as it lives.
    func testModelKeepsItsShortcutsAlive() {
        let model = iTermHotkeyPreferencesModel()
        weak var weakPrimary: iTermShortcut?
        weak var weakAlternate: iTermShortcut?
        weak var weakFromDictionary: iTermShortcut?
        autoreleasepool {
            let primary = shortcut(keyCode: 49, characters: " ", charactersIgnoringModifiers: " ")
            let alternate = shortcut(keyCode: 3, characters: "f", charactersIgnoringModifiers: "f")
            model.primaryShortcut = primary
            model.alternateShortcuts = [alternate]
            weakPrimary = primary
            weakAlternate = alternate
        }
        XCTAssertNotNil(weakPrimary)
        XCTAssertNotNil(weakAlternate)
        XCTAssertTrue(model.primaryShortcut === weakPrimary)

        autoreleasepool {
            model.alternateShortcutDictionaries = [["keyCode": NSNumber(value: 5)]]
            weakFromDictionary = model.alternateShortcuts?.first
        }
        XCTAssertNil(weakAlternate)
        XCTAssertNotNil(weakFromDictionary)
    }

    // Once the last reference to the model goes, the model and the shortcuts
    // only it held are freed.
    func testModelAndItsShortcutsAreFreedWithTheLastReference() {
        weak var weakModel: iTermHotkeyPreferencesModel?
        weak var weakPrimary: iTermShortcut?
        weak var weakAlternate: iTermShortcut?
        autoreleasepool {
            let model = iTermHotkeyPreferencesModel()
            let primary = shortcut(keyCode: 49, characters: " ", charactersIgnoringModifiers: " ")
            let alternate = shortcut(keyCode: 3, characters: "f", charactersIgnoringModifiers: "f")
            model.primaryShortcut = primary
            model.alternateShortcuts = [alternate]
            _ = model.dictionaryValue
            _ = model.alternateShortcutDictionaries
            _ = model.hotKeyAssigned
            weakModel = model
            weakPrimary = primary
            weakAlternate = alternate
        }
        XCTAssertNil(weakModel)
        XCTAssertNil(weakPrimary)
        XCTAssertNil(weakAlternate)
    }

    // MARK: - hotKeyAssigned

    func testAssignedPrimaryShortcutAssignsTheHotKey() {
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = shortcut(keyCode: 0)
        XCTAssertFalse(model.hotKeyAssigned)
        model.primaryShortcut = shortcut(keyCode: 0, characters: "", charactersIgnoringModifiers: "a")
        XCTAssertTrue(model.hotKeyAssigned)
        model.primaryShortcut = shortcut(keyCode: 0, characters: "x", charactersIgnoringModifiers: "")
        XCTAssertTrue(model.hotKeyAssigned)
        model.primaryShortcut = shortcut(keyCode: 49)
        XCTAssertTrue(model.hotKeyAssigned)
        model.primaryShortcut = nil
        XCTAssertFalse(model.hotKeyAssigned)
    }

    func testModifierActivationAssignsTheHotKey() {
        let model = iTermHotkeyPreferencesModel()
        model.modifierActivation = .option
        XCTAssertFalse(model.hotKeyAssigned)
        model.hasModifierActivation = true
        XCTAssertTrue(model.hotKeyAssigned)
    }

    // An alternate shortcut counts when it has characters, characters
    // ignoring modifiers, or a key code; one is enough.
    func testAlternateShortcutsAssignTheHotKey() {
        let model = iTermHotkeyPreferencesModel()
        model.alternateShortcuts = []
        XCTAssertFalse(model.hotKeyAssigned)

        model.alternateShortcuts = [shortcut(keyCode: 0, characters: "", charactersIgnoringModifiers: "")]
        XCTAssertFalse(model.hotKeyAssigned)

        model.alternateShortcuts = [shortcut(keyCode: 0, characters: "x", charactersIgnoringModifiers: "")]
        XCTAssertTrue(model.hotKeyAssigned)

        model.alternateShortcuts = [shortcut(keyCode: 0, characters: "", charactersIgnoringModifiers: "y")]
        XCTAssertTrue(model.hotKeyAssigned)

        model.alternateShortcuts = [shortcut(keyCode: 0), shortcut(keyCode: 7)]
        XCTAssertTrue(model.hotKeyAssigned)
    }

    // MARK: - Alternate shortcut dictionaries

    func testAlternateShortcutDictionariesRoundTrip() throws {
        let model = iTermHotkeyPreferencesModel()
        let stored: [AnyHashable: Any] = ["keyCode": NSNumber(value: 49),
                                          "modifiers": NSNumber(value: 0x100000),
                                          "characters": " ",
                                          "charactersIgnoringModifiers": "a"]
        model.alternateShortcutDictionaries = [stored]
        let shortcuts = try XCTUnwrap(model.alternateShortcuts)
        XCTAssertEqual(shortcuts.count, 1)
        XCTAssertEqual(shortcuts.first?.keyCode, 49)
        XCTAssertEqual(shortcuts.first?.modifiers.rawValue, 0x100000)
        XCTAssertEqual(shortcuts.first?.characters, " ")
        XCTAssertEqual(shortcuts.first?.charactersIgnoringModifiers, "a")
        let dictionaries: [[AnyHashable: Any]] = try XCTUnwrap(model.alternateShortcutDictionaries)
        XCTAssertEqual(dictionaries.map { NSDictionary(dictionary: $0) }, [NSDictionary(dictionary: stored)])
    }

    // Each dictionary is the shortcut's own dictionaryValue, in the order of
    // the shortcuts.
    func testAlternateShortcutDictionariesAreTheShortcutsDictionaries() throws {
        let model = iTermHotkeyPreferencesModel()
        let first = shortcut(keyCode: 3, modifiers: 0x100000, characters: "f", charactersIgnoringModifiers: "f")
        let second = shortcut(keyCode: 0)
        model.alternateShortcuts = [first, second]
        let dictionaries: [[AnyHashable: Any]] = try XCTUnwrap(model.alternateShortcutDictionaries)
        XCTAssertEqual(dictionaries.map { NSDictionary(dictionary: $0) },
                       [first.dictionaryValue as NSDictionary, second.dictionaryValue as NSDictionary])
    }

    // An empty dictionary makes no shortcut and is dropped; the others keep
    // their order.
    func testEmptyAlternateShortcutDictionaryIsDropped() throws {
        let model = iTermHotkeyPreferencesModel()
        model.alternateShortcutDictionaries = [["keyCode": NSNumber(value: 5)],
                                               [:],
                                               ["keyCode": NSNumber(value: 3)]]
        let shortcuts = try XCTUnwrap(model.alternateShortcuts)
        XCTAssertEqual(shortcuts.map { $0.keyCode }, [5, 3])
    }

    func testEmptyAlternateShortcutDictionariesGiveAnEmptyList() {
        let model = iTermHotkeyPreferencesModel()
        model.alternateShortcutDictionaries = []
        XCTAssertEqual(model.alternateShortcuts?.count, 0)
        XCTAssertEqual(model.alternateShortcutDictionaries?.count, 0)

        model.alternateShortcutDictionaries = [[:]]
        XCTAssertEqual(model.alternateShortcuts?.count, 0)
    }

    func testNilAlternateShortcutDictionaries() {
        let model = iTermHotkeyPreferencesModel()
        model.alternateShortcuts = [shortcut(keyCode: 3, characters: "f", charactersIgnoringModifiers: "f")]
        model.alternateShortcutDictionaries = nil
        XCTAssertNil(model.alternateShortcuts)
        XCTAssertNil(model.alternateShortcutDictionaries)
    }

    // MARK: - dictionaryValue

    // A model with nothing set, as a literal with the key strings the
    // profile stores.
    func testDictionaryValueOfANewModel() {
        let expected: NSDictionary = [
            "Has Hotkey": NSNumber(value: false),
            "HotKey Activated By Modifier": NSNumber(value: false),
            "HotKey Modifier Activation": NSNumber(value: UInt(0)),
            "HotKey Key Code": NSNumber(value: UInt(0)),
            "HotKey Characters": "",
            "HotKey Characters Ignoring Modifiers": "",
            "HotKey Modifier Flags": NSNumber(value: UInt(0)),
            "HotKey Window AutoHides": NSNumber(value: true),
            "HotKey Window Reopens On Activation": NSNumber(value: false),
            "HotKey Window Animates": NSNumber(value: true),
            "HotKey Window Floats": NSNumber(value: false),
            "HotKey Window Dock Click Action": NSNumber(value: UInt(0)),
            "HotKey Alternate Shortcuts": NSArray(),
        ]
        XCTAssertEqual(dictionary(of: iTermHotkeyPreferencesModel()), expected)
    }

    func testDictionaryValueOfAFilledModel() {
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = shortcut(keyCode: 49, modifiers: 0x80000, characters: " ", charactersIgnoringModifiers: "a")
        model.hasModifierActivation = true
        model.modifierActivation = .option
        model.autoHide = false
        model.showAutoHiddenWindowOnAppActivation = true
        model.animate = false
        model.floats = true
        model.dockPreference = .showIfNoOtherWindowsOpen
        let alternate = shortcut(keyCode: 3, modifiers: 0x100000, characters: "f", charactersIgnoringModifiers: "f")
        model.alternateShortcuts = [alternate]

        let expected: NSDictionary = [
            KEY_HAS_HOTKEY: NSNumber(value: true),
            KEY_HOTKEY_ACTIVATE_WITH_MODIFIER: NSNumber(value: true),
            KEY_HOTKEY_MODIFIER_ACTIVATION: NSNumber(value: UInt(2)),
            KEY_HOTKEY_KEY_CODE: NSNumber(value: UInt(49)),
            KEY_HOTKEY_CHARACTERS: " ",
            KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS: "a",
            KEY_HOTKEY_MODIFIER_FLAGS: NSNumber(value: UInt(0x80000)),
            KEY_HOTKEY_AUTOHIDE: NSNumber(value: false),
            KEY_HOTKEY_REOPEN_ON_ACTIVATION: NSNumber(value: true),
            KEY_HOTKEY_ANIMATE: NSNumber(value: false),
            KEY_HOTKEY_FLOAT: NSNumber(value: true),
            KEY_HOTKEY_DOCK_CLICK_ACTION: NSNumber(value: UInt(2)),
            KEY_HOTKEY_ALTERNATE_SHORTCUTS: [alternate.dictionaryValue as NSDictionary] as NSArray,
        ]
        XCTAssertEqual(dictionary(of: model), expected)
    }

    // The stored "Has Hotkey" is hotKeyAssigned, so a hotkey that is only a
    // double-tapped modifier or only an additional shortcut still counts.
    func testDictionaryValueHasHotkeyWithoutAPrimaryShortcut() {
        let modifierOnly = iTermHotkeyPreferencesModel()
        modifierOnly.hasModifierActivation = true
        XCTAssertEqual(dictionary(of: modifierOnly)[KEY_HAS_HOTKEY] as? NSNumber, NSNumber(value: true))

        let assignedAlternateOnly = iTermHotkeyPreferencesModel()
        assignedAlternateOnly.alternateShortcuts = [shortcut(keyCode: 3)]
        XCTAssertEqual(dictionary(of: assignedAlternateOnly)[KEY_HAS_HOTKEY] as? NSNumber, NSNumber(value: true))

        let unassignedAlternateOnly = iTermHotkeyPreferencesModel()
        unassignedAlternateOnly.alternateShortcuts = [shortcut(keyCode: 0)]
        XCTAssertEqual(dictionary(of: unassignedAlternateOnly)[KEY_HAS_HOTKEY] as? NSNumber, NSNumber(value: false))
    }

    // A primary shortcut with no characters stores empty strings, not
    // missing values.
    func testDictionaryValueOfAShortcutWithNoCharacters() {
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = shortcut(keyCode: 7, modifiers: 0x40000)
        let value = dictionary(of: model)
        XCTAssertEqual(value[KEY_HOTKEY_CHARACTERS] as? String, "")
        XCTAssertEqual(value[KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS] as? String, "")
        XCTAssertEqual(value[KEY_HOTKEY_KEY_CODE] as? NSNumber, NSNumber(value: UInt(7)))
        XCTAssertEqual(value[KEY_HOTKEY_MODIFIER_FLAGS] as? NSNumber, NSNumber(value: UInt(0x40000)))
        XCTAssertEqual(value[KEY_HAS_HOTKEY] as? NSNumber, NSNumber(value: true))
    }

    // The modifier flags are what the shortcut's modifiers getter reports,
    // which adds the numeric pad flag for the arrow keys' key codes.
    func testDictionaryValueTakesTheShortcutsReportedModifiers() {
        let model = iTermHotkeyPreferencesModel()
        let arrow = shortcut(keyCode: UInt(NSUpArrowFunctionKey), modifiers: NSEvent.ModifierFlags.command.rawValue)
        model.primaryShortcut = arrow
        let expected = NSEvent.ModifierFlags.command.rawValue | NSEvent.ModifierFlags.numericPad.rawValue
        XCTAssertEqual(arrow.modifiers.rawValue, expected)
        XCTAssertEqual(dictionary(of: model)[KEY_HOTKEY_MODIFIER_FLAGS] as? NSNumber, NSNumber(value: expected))
    }

    // The numbers have the types the profile has always held: booleans for
    // the switches, and for codes, flags and choices whatever NSNumber makes
    // of an NSUInteger. The strings are strings and the alternates an array
    // of dictionaries.
    func testDictionaryValueTypes() throws {
        let model = iTermHotkeyPreferencesModel()
        model.primaryShortcut = shortcut(keyCode: 49, modifiers: 0x80000, characters: " ", charactersIgnoringModifiers: " ")
        model.modifierActivation = .command
        model.dockPreference = .alwaysShow
        model.alternateShortcuts = [shortcut(keyCode: 3)]
        let value = dictionary(of: model)
        for key in [KEY_HAS_HOTKEY, KEY_HOTKEY_ACTIVATE_WITH_MODIFIER, KEY_HOTKEY_AUTOHIDE,
                    KEY_HOTKEY_REOPEN_ON_ACTIVATION, KEY_HOTKEY_ANIMATE, KEY_HOTKEY_FLOAT] {
            let number = try XCTUnwrap(value[key] as? NSNumber, key)
            XCTAssertTrue(CFGetTypeID(number) == CFBooleanGetTypeID(), key)
        }
        for key in [KEY_HOTKEY_MODIFIER_ACTIVATION, KEY_HOTKEY_KEY_CODE, KEY_HOTKEY_MODIFIER_FLAGS,
                    KEY_HOTKEY_DOCK_CLICK_ACTION] {
            let number = try XCTUnwrap(value[key] as? NSNumber, key)
            XCTAssertEqual(String(cString: number.objCType),
                           String(cString: NSNumber(value: number.uintValue).objCType),
                           key)
            XCTAssertFalse(CFGetTypeID(number) == CFBooleanGetTypeID(), key)
        }
        XCTAssertEqual(value[KEY_HOTKEY_MODIFIER_ACTIVATION] as? NSNumber, NSNumber(value: UInt(3)))
        XCTAssertEqual(value[KEY_HOTKEY_DOCK_CLICK_ACTION] as? NSNumber, NSNumber(value: UInt(1)))
        XCTAssertTrue(value[KEY_HOTKEY_CHARACTERS] is NSString)
        XCTAssertTrue(value[KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS] is NSString)
        let alternates = try XCTUnwrap(value[KEY_HOTKEY_ALTERNATE_SHORTCUTS] as? NSArray)
        XCTAssertEqual(alternates.count, 1)
        XCTAssertTrue(alternates.firstObject is NSDictionary)
        XCTAssertEqual(value.count, 13)
    }
}
