//
//  ProfileColorModes.swift
//  iTerm2
//
//  What turning “Use separate colors for light and dark mode” on or off writes to a profile. With
//  modes on, each color setting has a light and a dark copy (“Foreground Color (Light)”); turning
//  them on seeds the copies from the shared value, and turning them off keeps the mode being
//  edited. Shared by the classic Colors pane and the new Settings window's Colors page.
//

import AppKit

@objc(iTermProfileColorModes)
final class ProfileColorModes: NSObject {
    /// Settings on the Colors pane that apply in both modes, so they have no light and dark copies.
    @objc static let modeIndependentKeys: Set<String> = [
        KEY_BINDINGS,
        KEY_USE_SEPARATE_COLORS_FOR_LIGHT_AND_DARK_MODE,
        KEY_USE_THEME_MARK_COLORS,
    ]

    /// Whether a setting has light and dark copies when modes are on.
    @objc static func hasModes(_ key: String) -> Bool {
        !modeIndependentKeys.contains(key)
    }

    /// The setting's copy for a mode.
    @objc(key:forDarkMode:)
    static func key(_ key: String, dark: Bool) -> String {
        key + (dark ? COLORS_DARK_MODE_SUFFIX : COLORS_LIGHT_MODE_SUFFIX)
    }

    /// What to write when modes are turned on: each setting's shared value (or its default) as its
    /// light and dark copies, except copies the profile already has, which are kept.
    @objc(valuesForTurningModesOnInProfile:keys:)
    static func valuesForTurningModesOn(in profile: [AnyHashable: Any], keys: [String]) -> [String: Any] {
        var result = [String: Any]()
        for baseKey in keys where hasModes(baseKey) {
            guard let value = iTermProfilePreferences.object(forKey: baseKey, inProfile: profile) else {
                DLog("No value for \(baseKey)")
                continue
            }
            for dark in [false, true] {
                let modeKey = key(baseKey, dark: dark)
                if profile[modeKey] != nil {
                    DLog("Keep existing \(modeKey)")
                    continue
                }
                result[modeKey] = value
            }
        }
        return result
    }

    /// What to write when modes are turned off: the copies for the mode being edited, as the
    /// shared values.
    @objc(valuesForTurningModesOffInProfile:keys:dark:)
    static func valuesForTurningModesOff(in profile: [AnyHashable: Any], keys: [String], dark: Bool) -> [String: Any] {
        var result = [String: Any]()
        for baseKey in keys where hasModes(baseKey) {
            let modeKey = key(baseKey, dark: dark)
            guard let value = iTermProfilePreferences.object(forKey: modeKey, inProfile: profile) else {
                DLog("No value for \(modeKey)")
                continue
            }
            result[baseKey] = value
        }
        return result
    }
}
