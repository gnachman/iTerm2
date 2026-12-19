//
//  iTermPresetKeyMappingsTests.swift
//  ModernTests
//
//  iTermPresetKeyMappings reads the key binding presets bundled with the app
//  (PresetKeyMappings.plist for profiles, DefaultGlobalKeyMap.plist for the
//  global key map) and applies them to a profile or to the global key map.
//  These tests compare each class method's result with the bundled files read
//  directly, so they keep passing when the presets' contents change.
//

import XCTest
@testable import iTerm2SharedARC

final class iTermPresetKeyMappingsTests: XCTestCase {
    private static let globalKeyMapDefaultsKey = "GlobalKeyMap"
    private static let naturalTextEditing = "Natural Text Editing"
    private static let unknownPreset = "No Such Preset"
    /// A serialized keystroke (Control-A) that no bundled preset binds.
    private static let unboundKey = "0x1-0x40000"
    private static let unboundAction: NSDictionary = ["Action": 11, "Text": "0x2"]

    private var savedGlobalKeyMap: [AnyHashable: Any] = [:]
    private var savedGlobalKeyMapDefault: Any?

    override func setUp() {
        super.setUp()
        savedGlobalKeyMap = iTermKeyMappings.globalKeyMap()
        savedGlobalKeyMapDefault = iTermUserDefaults.userDefaults().object(forKey: Self.globalKeyMapDefaultsKey)
    }

    override func tearDown() {
        // Put the global key map, and the user default that stores it, back as they were.
        iTermKeyMappings.suppressNotifications {
            iTermKeyMappings.setGlobalKeyMap(savedGlobalKeyMap)
        }
        if savedGlobalKeyMapDefault == nil {
            iTermUserDefaults.userDefaults().removeObject(forKey: Self.globalKeyMapDefaultsKey)
        }
        super.tearDown()
    }

    // MARK: - Helpers

    /// The bundled property list with this name, read directly.
    private func bundledPlist(_ name: String) throws -> NSDictionary {
        let path = try XCTUnwrap(Bundle(for: iTermKeyMappings.self).path(forResource: name, ofType: "plist"))
        return try XCTUnwrap(NSDictionary(contentsOfFile: path))
    }

    // The class's dictionary results reach Swift either as a Swift dictionary or as an
    // optional NSDictionary, depending on how the class declares them. These two overloads
    // turn either into an optional NSDictionary so that one test body serves both.
    private func asNSDictionary(_ value: [AnyHashable: Any]) -> NSDictionary? {
        value as NSDictionary
    }

    private func asNSDictionary(_ value: NSDictionary?) -> NSDictionary? {
        value
    }

    /// The keys of a property list's dictionary, which are always strings.
    private func stringKeys(of map: NSDictionary) -> [String] {
        map.allKeys.compactMap { $0 as? String }
    }

    private func keystrokes(of map: NSDictionary) -> Set<iTermKeystroke> {
        Set(stringKeys(of: map).map { iTermKeystroke(serialized: $0) })
    }

    // MARK: - Reading the bundled files

    func testReadPresetKeyMappingsFromPlistReadsTheNamedBundledPlist() throws {
        let presets = asNSDictionary(iTermPresetKeyMappings.read(fromPlist: "PresetKeyMappings"))
        XCTAssertEqual(presets, try bundledPlist("PresetKeyMappings"))
        let global = asNSDictionary(iTermPresetKeyMappings.read(fromPlist: "DefaultGlobalKeyMap"))
        XCTAssertEqual(global, try bundledPlist("DefaultGlobalKeyMap"))
    }

    func testReadPresetKeyMappingsFromPlistGivesNothingForAMissingPlist() {
        let missing = asNSDictionary(iTermPresetKeyMappings.read(fromPlist: "NoSuchPresetFile"))
        XCTAssertEqual(missing?.count ?? 0, 0)
    }

    func testBuiltInPresetKeyMappingsAreThePresetKeyMappingsPlist() throws {
        let builtIn = asNSDictionary(iTermPresetKeyMappings.builtInPresetKeyMappings())
        XCTAssertEqual(builtIn, try bundledPlist("PresetKeyMappings"))
    }

    func testDefaultGlobalKeyMapIsTheBundledPlist() throws {
        let map = asNSDictionary(iTermPresetKeyMappings.defaultGlobalKeyMap())
        XCTAssertEqual(map, try bundledPlist("DefaultGlobalKeyMap"))
    }

    // MARK: - Names

    func testGlobalPresetNamesIsFactoryDefaultsAlone() {
        let names = iTermPresetKeyMappings.globalPresetNames()
        XCTAssertEqual(names.count, 1)
        XCTAssertEqual(names.first as? String, "Factory Defaults")
    }

    /// The names come in the bundled dictionary's own key order, which the menu of presets shows.
    func testPresetKeyMappingsNamesAreThePlistsKeysInTheirOrder() throws {
        let expected = stringKeys(of: try bundledPlist("PresetKeyMappings"))
        let names = iTermPresetKeyMappings.presetKeyMappingsNames().map { $0 as? String }
        XCTAssertEqual(names, expected)
        XCTAssertTrue(expected.contains(Self.naturalTextEditing))
    }

    // MARK: - Every binding of every preset

    /// One tuple per binding, preset by preset and binding by binding in each dictionary's
    /// own order, each holding the parsed keystroke and action.
    func testKeystrokeTuplesInAllPresetsListsEveryBindingInOrder() throws {
        var expected = [(String, NSDictionary)]()
        for case let (_, preset as NSDictionary) in try bundledPlist("PresetKeyMappings") {
            for case let (key as String, mapping as [AnyHashable: Any]) in preset {
                let action = try XCTUnwrap(iTermKeyBindingAction.withDictionary(mapping))
                expected.append((iTermKeystroke(serialized: key).serialized,
                                 action.dictionaryValue as NSDictionary))
            }
        }
        XCTAssertGreaterThan(expected.count, 0)

        let tuples = iTermPresetKeyMappings.keystrokeTuplesInAllPresets()
        XCTAssertEqual(tuples.count, expected.count)
        for (tuple, (serialized, action)) in zip(tuples, expected) {
            XCTAssertEqual(tuple.firstObject?.serialized, serialized)
            XCTAssertEqual(tuple.secondObject?.dictionaryValue as NSDictionary?, action)
        }
    }

    // MARK: - Keystrokes a preset would change

    func testKeystrokesInKeyMappingPresetAreThatPresetsKeys() throws {
        let preset = try XCTUnwrap(try bundledPlist("PresetKeyMappings")[Self.naturalTextEditing] as? NSDictionary)
        let keystrokes = iTermPresetKeyMappings.keystrokesInKeyMappingPreset(withName: Self.naturalTextEditing)
        XCTAssertEqual(keystrokes, self.keystrokes(of: preset))
        XCTAssertEqual(keystrokes.count, preset.count)
    }

    func testKeystrokesInAnUnknownPresetAreNone() {
        XCTAssertEqual(iTermPresetKeyMappings.keystrokesInKeyMappingPreset(withName: Self.unknownPreset).count, 0)
    }

    /// The name is not looked at: every global preset is the default global key map.
    func testKeystrokesInGlobalPresetAreTheDefaultGlobalKeyMapsKeys() throws {
        let expected = keystrokes(of: try bundledPlist("DefaultGlobalKeyMap"))
        XCTAssertGreaterThan(expected.count, 0)
        XCTAssertEqual(iTermPresetKeyMappings.keystrokes(inGlobalPreset: "Factory Defaults"), expected)
        XCTAssertEqual(iTermPresetKeyMappings.keystrokes(inGlobalPreset: Self.unknownPreset), expected)
    }

    // MARK: - Loading a preset into a profile

    private func profileWithKeyboardMap(_ map: NSDictionary) -> [AnyHashable: Any] {
        ["Name": "Preset Test", KEY_GUID: "preset-test-guid", KEY_KEYBOARD_MAP: map]
    }

    func testLoadingAPresetIntoAProfileReplacingAllUsesThePresetAsTheMap() throws {
        let preset = try XCTUnwrap(try bundledPlist("PresetKeyMappings")[Self.naturalTextEditing] as? NSDictionary)
        let source = profileWithKeyboardMap([Self.unboundKey: Self.unboundAction])

        let result = iTermPresetKeyMappings.profile(byLoadingPresetNamed: Self.naturalTextEditing,
                                                    intoProfile: source,
                                                    byReplacingAll: true)

        XCTAssertEqual(result[KEY_KEYBOARD_MAP] as? NSDictionary, preset)
        XCTAssertEqual(result["Name"] as? String, "Preset Test")
        XCTAssertEqual(result[KEY_GUID] as? String, "preset-test-guid")
        XCTAssertEqual(result.count, source.count)
    }

    /// Without replacing, the profile keeps its other bindings, and the preset's binding wins
    /// for a keystroke both have.
    func testLoadingAPresetIntoAProfileWithoutReplacingMergesIntoTheMap() throws {
        let preset = try XCTUnwrap(try bundledPlist("PresetKeyMappings")[Self.naturalTextEditing] as? NSDictionary)
        let sharedKey = try XCTUnwrap(preset.allKeys.first as? String)
        let source = profileWithKeyboardMap([Self.unboundKey: Self.unboundAction,
                                             sharedKey: Self.unboundAction])

        let result = iTermPresetKeyMappings.profile(byLoadingPresetNamed: Self.naturalTextEditing,
                                                    intoProfile: source,
                                                    byReplacingAll: false)

        let map = try XCTUnwrap(result[KEY_KEYBOARD_MAP] as? NSDictionary)
        XCTAssertEqual(map[Self.unboundKey] as? NSDictionary, Self.unboundAction)
        XCTAssertEqual(map.count, preset.count + 1)
        for case let (key as String, mapping) in preset {
            let serialized = iTermKeystroke(serialized: key).serialized
            XCTAssertEqual(map[serialized] as? NSDictionary, mapping as? NSDictionary, serialized)
        }
        XCTAssertEqual(result["Name"] as? String, "Preset Test")
    }

    /// A profile with no key map gets exactly the preset's bindings. Merging rewrites each key in
    /// the keystroke's own serialized form, which for some of the bundled keys (“f702-0x280000”)
    /// differs from how the file spells them.
    func testLoadingAPresetWithoutReplacingIntoAProfileWithNoMap() throws {
        let preset = try XCTUnwrap(try bundledPlist("PresetKeyMappings")[Self.naturalTextEditing] as? NSDictionary)
        let source: [AnyHashable: Any] = ["Name": "Preset Test"]

        let result = iTermPresetKeyMappings.profile(byLoadingPresetNamed: Self.naturalTextEditing,
                                                    intoProfile: source,
                                                    byReplacingAll: false)

        let map = try XCTUnwrap(result[KEY_KEYBOARD_MAP] as? NSDictionary)
        XCTAssertEqual(map.count, preset.count)
        XCTAssertEqual(keystrokes(of: map), keystrokes(of: preset))
        let expectedKeys = Set(stringKeys(of: preset).map { iTermKeystroke(serialized: $0).serialized })
        XCTAssertNotEqual(expectedKeys, Set(stringKeys(of: preset)))
        XCTAssertEqual(Set(stringKeys(of: map)), expectedKeys)
    }

    /// Replacing with a preset that does not exist removes the profile's key map.
    func testLoadingAnUnknownPresetReplacingAllRemovesTheMap() {
        let source = profileWithKeyboardMap([Self.unboundKey: Self.unboundAction])

        let result = iTermPresetKeyMappings.profile(byLoadingPresetNamed: Self.unknownPreset,
                                                    intoProfile: source,
                                                    byReplacingAll: true)

        XCTAssertNil(result[KEY_KEYBOARD_MAP])
        XCTAssertEqual(result["Name"] as? String, "Preset Test")
        XCTAssertEqual(result.count, source.count - 1)
    }

    /// Merging a preset that does not exist leaves the profile's key map as it was.
    func testLoadingAnUnknownPresetWithoutReplacingKeepsTheMap() {
        let source = profileWithKeyboardMap([Self.unboundKey: Self.unboundAction])

        let result = iTermPresetKeyMappings.profile(byLoadingPresetNamed: Self.unknownPreset,
                                                    intoProfile: source,
                                                    byReplacingAll: false)

        XCTAssertEqual(result[KEY_KEYBOARD_MAP] as? NSDictionary, [Self.unboundKey: Self.unboundAction] as NSDictionary)
        XCTAssertEqual(result.count, source.count)
    }

    // MARK: - Loading the global preset

    func testSettingTheGlobalPresetReplacingAllStoresTheDefaultMap() throws {
        let defaultMap = try bundledPlist("DefaultGlobalKeyMap")
        iTermKeyMappings.suppressNotifications {
            iTermKeyMappings.setGlobalKeyMap([Self.unboundKey: Self.unboundAction])
            iTermPresetKeyMappings.setGlobalKeyMappingsToPreset("Factory Defaults", byReplacingAll: true)
        }
        XCTAssertEqual(iTermKeyMappings.globalKeyMap() as NSDictionary, defaultMap)
        XCTAssertEqual(iTermUserDefaults.userDefaults().object(forKey: Self.globalKeyMapDefaultsKey) as? NSDictionary,
                       defaultMap)
    }

    /// Without replacing, the global map keeps its other bindings, and the default map's binding
    /// wins for a keystroke both have.
    func testSettingTheGlobalPresetWithoutReplacingMergesIntoTheMap() throws {
        let defaultMap = try bundledPlist("DefaultGlobalKeyMap")
        let sharedKey = try XCTUnwrap(defaultMap.allKeys.first as? String)
        iTermKeyMappings.suppressNotifications {
            iTermKeyMappings.setGlobalKeyMap([Self.unboundKey: Self.unboundAction,
                                              sharedKey: Self.unboundAction])
            iTermPresetKeyMappings.setGlobalKeyMappingsToPreset("Factory Defaults", byReplacingAll: false)
        }
        let map = iTermKeyMappings.globalKeyMap() as NSDictionary
        XCTAssertEqual(map[Self.unboundKey] as? NSDictionary, Self.unboundAction)
        XCTAssertEqual(map.count, defaultMap.count + 1)
        for case let (key as String, mapping) in defaultMap {
            let serialized = iTermKeystroke(serialized: key).serialized
            XCTAssertEqual(map[serialized] as? NSDictionary, mapping as? NSDictionary, serialized)
        }
        XCTAssertEqual(iTermUserDefaults.userDefaults().object(forKey: Self.globalKeyMapDefaultsKey) as? NSDictionary,
                       map)
    }
}
