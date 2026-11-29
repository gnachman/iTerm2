//
//  SettingsKeysGeneratorTests.swift
//  ModernTests
//
//  Generates sources/Settings/Framework/SettingsKeys.generated.swift, the typed keys for every
//  global and profile setting, from the default-value tables in iTermPreferences and
//  iTermProfilePreferences. A key's type comes from its default value; keys whose default is
//  null, and profile keys with no default, take their type from explicitTypes below. This fails
//  if the generated file is out of date (for example, a setting was added). To update it:
//
//    TEST_RUNNER_ITERM2_UPDATE_SETTINGS_KEYS=1 tools/run_tests.expect \
//        ModernTests/SettingsKeysGeneratorTests
//

import XCTest
@testable import iTerm2SharedARC

final class SettingsKeysGeneratorTests: XCTestCase {
    private static let generatedFile = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("sources/Settings/Framework/SettingsKeys.generated.swift")

    /// Deprecated global settings, which get no typed key. (Each has a _Deprecated or
    /// “Deprecated” constant in iTermPreferences.m.)
    private static let deprecatedKeys: Set<String> = [
        "Control", "HideTabCloseButton", "HotKeyBookmark", "HotKeyTogglesWindow", "HotkeyAutoHides",
        "JobName", "RememberWindowPositions", "ShowBookmarkName", "SmartPlacement", "TabStyle",
    ]

    /// Types for keys whose type can't be inferred from a default value, or whose default is
    /// written as a different type than the setting is stored as.
    private static let explicitTypes: [String: String] = [
        // Global settings whose default is null.
        "CustomScriptsFolder": "String",
        "KeyboardLocale": "String",
        "PrefsCustomFolder": "String",

        // Global settings stored as doubles whose default is written as an integer.
        "AI Timeout": "Double",
        "Default Toolbelt Width": "Double",
        "LeftTabBarWidth": "Double",

        // A synthetic global setting shown as a checkbox.
        "PhonyOpenTmuxWindowsAsTabsInAttachingWindow": "Bool",

        // Profile settings whose default is null.
        "Background Image Folder Location": "String",
        "Background Image Location": "String",
        "Browser Extensions Root": "String",
        "Shortcut": "String",
        "Tab Color": "[String: Any]",
        "Tab Color (Dark)": "[String: Any]",
        "Tab Color (Light)": "[String: Any]",
        "Tab Content Layout": "[Any]",
        "Tags": "[Any]",
        "Title Function": "[Any]",
        "Underline Color": "[String: Any]",
        "Underline Color (Dark)": "[String: Any]",
        "Underline Color (Light)": "[String: Any]",
        "tmux Pane Title": "String",

        // Profile settings stored as doubles whose default is written as an integer.
        "Browser Zoom": "Double",
        "Composer Top Offset": "Double",
        "Height Percentage": "Double",
        "Idle Period": "Double",
        "Width Percentage": "Double",

        // Profile settings whose value is computed (computedObjectDictionary) and that have no
        // default.
        "Badge Font": "String",
        "Badge Max Height": "Double",
        "Badge Max Width": "Double",
        "Badge Right Margin": "Double",
        "Badge Top Margin": "Double",

        // Profile settings with no default.
        "AWDS Pane Directory": "String",
        "AWDS Tab Directory": "String",
        "AWDS Window Directory": "String",
        "Bound Hosts": "[Any]",
        "Dynamic Profile Filename": "String",
        "Dynamic Profile Parent GUID": "String",
        "Dynamic Profile Parent Name": "String",
        "Guid": "String",
        "Is Dynamic Profile": "Bool",
        "Keyboard Map": "[String: Any]",
        "Non Ascii Font": "String",
        "Normal Font": "String",
        "Original Guid": "String",
        "Rewritable": "Bool",
        "Semantic History": "[String: Any]",
        "Smart Selection Rules": "[Any]",
        "Special Font Config": "String",
        "Touch Bar Map": "[String: Any]",
        "Triggers": "[Any]",
    ]

    /// The order types appear in the generated file.
    private static let typeOrder = ["Bool", "Int", "Double", "String", "[Any]", "[String: Any]"]

    func testGeneratedKeysAreUpToDate() throws {
        let expected = try Self.generate()
        if ProcessInfo.processInfo.environment["ITERM2_UPDATE_SETTINGS_KEYS"] == "1" {
            try expected.write(to: Self.generatedFile, atomically: true, encoding: .utf8)
            return
        }
        let actual = try String(contentsOf: Self.generatedFile, encoding: .utf8)
        XCTAssertEqual(actual, expected,
                       "SettingsKeys.generated.swift is out of date. Run with TEST_RUNNER_ITERM2_UPDATE_SETTINGS_KEYS=1 and review the diff.")
    }

    /// Every key in deprecatedKeys and explicitTypes must still exist, so the lists don't go stale.
    func testListsNameExistingKeys() {
        let global = Set((iTermPreferences.defaultValueMap() as [AnyHashable: Any]).keys.compactMap { $0 as? String })
        let computed = (iTermProfilePreferences.computedObjectDictionary() as? [AnyHashable: Any] ?? [:]).keys.compactMap { $0 as? String }
        let profile = Set(iTermProfilePreferences.allKeys()).union(computed)
        XCTAssertEqual(Self.deprecatedKeys.subtracting(global).sorted(), [], "No longer global settings")
        XCTAssertEqual(Set(Self.explicitTypes.keys).subtracting(global).subtracting(profile).sorted(), [],
                       "No longer settings")
    }

    func testIdentifiers() {
        XCTAssertEqual(Self.identifier(for: "QuitWhenAllWindowsClosed"), "quitWhenAllWindowsClosed")
        XCTAssertEqual(Self.identifier(for: "AICustomHeaders"), "aiCustomHeaders")
        XCTAssertEqual(Self.identifier(for: "AWDS Pane Directory"), "awdsPaneDirectory")
        XCTAssertEqual(Self.identifier(for: "Ansi 12 Color (Light)"), "ansi12ColorLight")
        XCTAssertEqual(Self.identifier(for: "tmux Pane Title"), "tmuxPaneTitle")
        XCTAssertEqual(Self.identifier(for: "Guid"), "guid")
        XCTAssertEqual(Self.identifier(for: "Use HFS+ Mapping"), "useHFSMapping")
        XCTAssertEqual(Self.identifier(for: "Default"), "`default`")
    }

    func testGeneratedKeysMatchTheirConstants() {
        XCTAssertEqual(GlobalKey<Bool>.quitWhenAllWindowsClosed.name, kPreferenceKeyQuitWhenAllWindowsClosed)
        let blinks: ProfileKey<Bool> = .blinkingCursor
        XCTAssertEqual(blinks.name, KEY_BLINKING_CURSOR)
    }

    /// A key's type, inferred from its default, must suit the control Settings uses for it. (For
    /// example, a field that stores a double whose default is written as an integer.)
    func testTypesSuitTheirControls() throws {
        let global = Dictionary(uniqueKeysWithValues: try Self.entries(defaults: iTermPreferences.defaultValueMap() as [AnyHashable: Any],
                                                                       keysWithoutDefaults: []).map { ($0.name, $0.type) })
        let profileDefaults = iTermProfilePreferences.defaultValueMap() as? [AnyHashable: Any] ?? [:]
        let profile = Dictionary(uniqueKeysWithValues: try Self.entries(defaults: profileDefaults,
                                                                        keysWithoutDefaults: []).map { ($0.name, $0.type) })
        var mismatches = Set<String>()
        SettingsTestPanel.withPanel(profileModel: SettingsTestPanel.makeProfileModel()) { panel in
            guard let panes = SettingsPanes.panes(of: panel) else {
                XCTFail("No panes")
                return
            }
            for viewController in panes.settings {
                let types = viewController is iTermProfilePreferencesBaseViewController ? profile : global
                for (_, info) in SettingsPanes.entries(of: viewController) {
                    guard let key = info.key, let type = types[key],
                          info.customSettingChangedHandler == nil,
                          !viewController.keyHasSyntheticGetter(key) else {
                        // Not a stored setting, or its control maps to the stored value in its own
                        // way (such as a popup that chooses among strings).
                        continue
                    }
                    let suitable = Self.suitableTypes(for: info.type)
                    if !suitable.contains(type) {
                        mismatches.insert("\(key): \(type), but its control is \(info.type.rawValue) (wants \(suitable.sorted()))")
                    }
                }
            }
        }
        XCTAssertEqual(mismatches.sorted(), [], "Add these keys to explicitTypes with the right type")
    }

    private static func suitableTypes(for type: PreferenceInfoType) -> Set<String> {
        switch type {
        case .checkbox, .invertedCheckbox:
            return ["Bool"]
        case .integerTextField, .unsignedIntegerTextField:
            // A double can be edited in an integer field; both are stored as numbers.
            return ["Int", "Double"]
        case .popup, .unsignedIntegerPopup, .matrix, .radioButton, .segmentedControl:
            return ["Int"]
        case .doubleTextField:
            return ["Double"]
        case .slider:
            // Sliders store their value with setFloat:.
            return ["Double"]
        case .stringTextField, .passwordTextField, .stringTextView, .stringPopup:
            return ["String"]
        case .tokenField:
            return ["[Any]", "String"]
        case .colorWell:
            return ["[String: Any]"]
        @unknown default:
            return []
        }
    }

    // MARK: - Generating

    private struct Entry {
        var identifier: String
        var name: String
        var type: String
    }

    private static func generate() throws -> String {
        let global = try entries(defaults: iTermPreferences.defaultValueMap() as [AnyHashable: Any],
                                 keysWithoutDefaults: [])
        let profileDefaults = iTermProfilePreferences.defaultValueMap() as? [AnyHashable: Any] ?? [:]
        let computed = (iTermProfilePreferences.computedObjectDictionary() as? [AnyHashable: Any] ?? [:]).keys.compactMap { $0 as? String }
        let profileKeys = Set(iTermProfilePreferences.allKeys()).union(computed)
        let withoutDefaults = profileKeys.subtracting(profileDefaults.keys.compactMap { $0 as? String })
        let profile = try entries(defaults: profileDefaults, keysWithoutDefaults: withoutDefaults)

        var lines = [
            "//",
            "//  SettingsKeys.generated.swift",
            "//  iTerm2",
            "//",
            "//  Generated by ModernTests/SettingsKeysGeneratorTests.swift from the default-value tables",
            "//  in iTermPreferences and iTermProfilePreferences. Don't edit it by hand; see that file.",
            "//",
            "",
            "import Foundation",
        ]
        for (keyType, entries) in [("GlobalKey", global), ("ProfileKey", profile)] {
            for valueType in typeOrder {
                let ofType = entries.filter { $0.type == valueType }.sorted { $0.identifier < $1.identifier }
                if ofType.isEmpty {
                    continue
                }
                lines.append("")
                lines.append("extension \(keyType) where Value == \(valueType) {")
                for entry in ofType {
                    lines.append("    static var \(entry.identifier): Self { Self(\(literal(entry.name))) }")
                }
                lines.append("}")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func entries(defaults: [AnyHashable: Any], keysWithoutDefaults: Set<String>) throws -> [Entry] {
        var result = [Entry]()
        var unknown = [String]()
        let names = defaults.keys.compactMap { $0 as? String } + keysWithoutDefaults
        for name in names where !deprecatedKeys.contains(name) {
            guard let type = explicitTypes[name] ?? defaults[name].flatMap(inferredType) else {
                unknown.append(name)
                continue
            }
            result.append(Entry(identifier: identifier(for: name), name: name, type: type))
        }
        XCTAssertEqual(unknown.sorted(), [], "Add these keys to explicitTypes in SettingsKeysGeneratorTests.swift")
        let duplicates = Dictionary(grouping: result, by: \.identifier).filter { $0.value.count > 1 }
        XCTAssertEqual(duplicates.keys.sorted(), [], "These keys map to the same Swift name")
        return result
    }

    private static func inferredType(_ value: Any) -> String? {
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return "Bool"
            }
            // Signed and unsigned integers are both Int: whether a default is unsigned follows how
            // its C enum happens to be declared, not how the setting is read.
            switch String(cString: number.objCType) {
            case "d", "f":
                return "Double"
            default:
                return "Int"
            }
        }
        if value is NSString {
            return "String"
        }
        if value is NSArray {
            return "[Any]"
        }
        if value is NSDictionary {
            return "[String: Any]"
        }
        return nil
    }

    // MARK: - Names

    private static let reservedWords: Set<String> = [
        "as", "associatedtype", "break", "case", "catch", "class", "continue", "default", "defer",
        "deinit", "do", "else", "enum", "fileprivate", "rethrows",
        "extension", "fallthrough", "false", "for", "func", "guard", "if", "import", "in", "init",
        "inout", "internal", "is", "let", "nil", "operator", "private", "protocol", "public",
        "repeat", "return", "self", "static", "struct", "subscript", "super", "switch", "throw",
        "throws", "true", "try", "typealias", "var", "where", "while",
    ]

    /// A Swift identifier for a key name: words split at spaces, punctuation and case changes, the
    /// first in lowercase and the rest capitalized (an acronym stays in capitals unless it's first).
    static func identifier(for name: String) -> String {
        var words = [String]()
        for token in name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            words += splitCamelCase(String(token))
        }
        guard let first = words.first else {
            return "_"
        }
        var result = first.lowercased()
        for word in words.dropFirst() {
            result += word.prefix(1).uppercased() + word.dropFirst()
        }
        if result.first?.isNumber == true {
            result = "key" + result.prefix(1).uppercased() + result.dropFirst()
        }
        return reservedWords.contains(result) ? "`\(result)`" : result
    }

    /// "AICustomHeaders" -> ["AI", "Custom", "Headers"]; "tmux" -> ["tmux"].
    private static func splitCamelCase(_ token: String) -> [String] {
        let characters = Array(token)
        var words = [String]()
        var current = ""
        for (i, character) in characters.enumerated() {
            if !current.isEmpty, character.isUppercase {
                let previous = characters[i - 1]
                let nextIsLowercase = i + 1 < characters.count && characters[i + 1].isLowercase
                if previous.isLowercase || previous.isNumber || (previous.isUppercase && nextIsLowercase) {
                    words.append(current)
                    current = ""
                }
            }
            current.append(character)
        }
        if !current.isEmpty {
            words.append(current)
        }
        return words
    }

    private static func literal(_ string: String) -> String {
        "\"" + string.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
}
