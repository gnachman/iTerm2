//
//  iTermPresetKeyMappings.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 3/21/20.
//

import Foundation

/// Reads the key binding presets bundled with the app and applies them. Profile presets come
/// from PresetKeyMappings.plist, a dictionary from preset name to key map; the one global
/// preset, “Factory Defaults”, is DefaultGlobalKeyMap.plist. A key map is a dictionary from a
/// serialized keystroke to the dictionary form of an iTermKeyBindingAction.
///
/// The bundled dictionaries are kept as NSDictionary rather than bridged to Swift dictionaries.
/// The order of an NSDictionary's keys is fixed by its contents, while a native Swift
/// dictionary's order changes from one launch to the next, and presetKeyMappingsNames() and
/// keystrokeTuplesInAllPresets() return their results in key order.
@objc(iTermPresetKeyMappings)
class iTermPresetKeyMappings: NSObject {
    private static let factoryDefaultsGlobalPreset = "Factory Defaults"

    /// Reads the bundled property list with this name. Returns nil when the bundle has no
    /// such file or the file does not hold a dictionary.
    @objc(readPresetKeyMappingsFromPlist:)
    static func read(fromPlist thePlist: String) -> NSDictionary? {
        guard let path = Bundle(for: self).path(forResource: thePlist, ofType: "plist") else {
            return nil
        }
        return NSDictionary(contentsOfFile: path)
    }

    /// The profile presets, keyed by preset name.
    @objc
    static func builtInPresetKeyMappings() -> NSDictionary? {
        read(fromPlist: "PresetKeyMappings")
    }

    /// Every binding in every profile preset whose keystroke and action can be parsed, preset
    /// by preset and binding by binding in each dictionary's key order.
    @objc
    static func keystrokeTuplesInAllPresets() -> [iTermTuple<iTermKeystroke, iTermKeyBindingAction>] {
        var result = [iTermTuple<iTermKeystroke, iTermKeyBindingAction>]()
        guard let builtins = builtInPresetKeyMappings() else {
            return result
        }
        for case let (_, preset as NSDictionary) in builtins {
            for case let (serializedKeystroke as String, mapping as [AnyHashable: Any]) in preset {
                // initWithSerialized: returns nil for a string it cannot parse although its
                // declaration says it never does. Binding the result as an optional detects that.
                let parsedKeystroke: iTermKeystroke? = iTermKeystroke(serialized: serializedKeystroke)
                guard let keystroke = parsedKeystroke,
                      let action = iTermKeyBindingAction.withDictionary(mapping) else {
                    continue
                }
                result.append(iTermTuple(object: keystroke, andObject: action))
            }
        }
        return result
    }

    @objc
    static func globalPresetNames() -> [Any] {
        [factoryDefaultsGlobalPreset]
    }

    /// The names of the profile presets, in the bundled dictionary's key order.
    @objc
    static func presetKeyMappingsNames() -> [Any] {
        builtInPresetKeyMappings()?.allKeys ?? []
    }

    /// Returns a copy of the profile whose key map is the named preset (when replaceAll is
    /// true) or the profile's key map with the preset's bindings merged in, the preset winning
    /// for a keystroke both bind. A name that is not a preset removes the key map when
    /// replacing and leaves it as it was when merging.
    @objc(profileByLoadingPresetNamed:intoProfile:byReplacingAll:)
    static func profile(byLoadingPresetNamed presetName: String,
                        intoProfile sourceProfile: [AnyHashable: Any],
                        byReplacingAll replaceAll: Bool) -> [AnyHashable: Any] {
        let preset = builtInPresetKeyMappings()?[presetName] as? NSDictionary
        let source = sourceProfile as NSDictionary
        // dictionaryBySettingObject:forKey: and dictionaryByRemovingObjectForKey: always return
        // a dictionary, although their declarations do not say so.
        let result: [AnyHashable: Any]?
        if replaceAll {
            if let preset {
                result = source.settingObject(preset, forKey: KEY_KEYBOARD_MAP)
            } else {
                // A name that is not a preset leaves the profile with no key map.
                result = source.removingObject(forKey: KEY_KEYBOARD_MAP)
            }
        } else {
            let sourceMap = source[KEY_KEYBOARD_MAP] as? NSDictionary ?? NSDictionary()
            let presetMap = preset as? [AnyHashable: Any] ?? [:]
            let updated = sourceMap.it_dictionary(byMergingSerializedKeystrokeKeyedDictionary: presetMap)
            result = source.settingObject(updated, forKey: KEY_KEYBOARD_MAP)
        }
        return result ?? [:]
    }

    /// The keystrokes the named profile preset binds; none for a name that is not a preset.
    @objc(keystrokesInKeyMappingPresetWithName:)
    static func keystrokesInKeyMappingPreset(withName presetName: String) -> Set<iTermKeystroke> {
        let preset = builtInPresetKeyMappings()?[presetName] as? NSDictionary
        return keystrokes(serializedIn: preset?.allKeys ?? [])
    }

    /// Loads the global preset into the global key map: the default global key map replaces
    /// it, or its bindings are merged in, winning for a keystroke both bind.
    @objc(setGlobalKeyMappingsToPreset:byReplacingAll:)
    static func setGlobalKeyMappingsToPreset(_ presetName: String, byReplacingAll replaceAll: Bool) {
        it_assert(presetName == factoryDefaultsGlobalPreset, "Unknown global preset \(presetName)")
        guard replaceAll else {
            let globalKeyMap = iTermKeyMappings.globalKeyMap() as NSDictionary
            let defaultMap = defaultGlobalKeyMap() as? [AnyHashable: Any] ?? [:]
            iTermKeyMappings.setGlobalKeyMap(
                globalKeyMap.it_dictionary(byMergingSerializedKeystrokeKeyedDictionary: defaultMap))
            return
        }
        guard let defaultMap = defaultGlobalKeyMap() as? [AnyHashable: Any] else {
            it_fatalError("DefaultGlobalKeyMap.plist is missing from the app bundle")
        }
        iTermKeyMappings.setGlobalKeyMap(defaultMap)
    }

    /// The bundled default global key map, or nil when the bundle lacks it.
    @objc
    static func defaultGlobalKeyMap() -> NSDictionary? {
        guard let path = Bundle(for: self).path(forResource: "DefaultGlobalKeyMap", ofType: "plist") else {
            return nil
        }
        return NSDictionary(contentsOfFile: path)
    }

    /// The keystrokes of the default global key map. Every global preset is that map, so the
    /// name is not used.
    @objc(keystrokesInGlobalPreset:)
    static func keystrokes(inGlobalPreset presetName: String) -> Set<iTermKeystroke> {
        keystrokes(serializedIn: defaultGlobalKeyMap()?.allKeys ?? [])
    }

    /// Parses each serialized keystroke, leaving out any that cannot be parsed.
    private static func keystrokes(serializedIn serializedKeystrokes: [Any]) -> Set<iTermKeystroke> {
        Set(serializedKeystrokes.compactMap { serialized -> iTermKeystroke? in
            // The keys of a property list's dictionaries are always strings.
            guard let string = serialized as? String else {
                return nil
            }
            // initWithSerialized: returns nil for a string it cannot parse although its
            // declaration says it never does. Returning the result as an optional detects that.
            let keystroke: iTermKeystroke? = iTermKeystroke(serialized: string)
            return keystroke
        })
    }
}
