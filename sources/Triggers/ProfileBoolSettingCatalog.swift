//
//  ProfileBoolSettingCatalog.swift
//  iTerm2SharedARC
//
//  Single source of truth for the profile boolean settings that the "Set Profile Setting" trigger
//  action can target. Used by both SetProfileBooleanTrigger (for its row description) and
//  ProfileBoolSettingPickerView (for the searchable picker), so the two cannot drift.
//

import AppKit

enum ProfileBoolSettingCatalog {
    struct Entry {
        let key: String
        let label: String
        let pathComponents: [String]
    }

    /// The eligible profile boolean settings, sorted by label. Reuses the same source and safety
    /// gate as the "Toggle Setting" key action (SettingsToggleCatalog): the new Settings window's
    /// profile checkboxes that are not hiddenFromActions. Use on the main thread.
    ///
    /// Two deliberate exclusions:
    ///   - Title reporting (KEY_ALLOW_TITLE_REPORTING): a trigger fires on (possibly hostile)
    ///     terminal output, unlike a key binding, and title reporting echoes attacker-influenced
    ///     data back into the input stream, so its worst case is more than cosmetic.
    ///   - Inverted checkboxes (.invertedCheckbox): PLAIN checkboxes only. The trigger writes the
    ///     On/Off value verbatim to the raw profile key (triggerSideEffectSetSessionSpecificProfileBool
    ///     stores @(value)), so an inverted-checkbox item labeled e.g. "Allow window resizing" set
    ///     to On would store KEY_DISABLE_WINDOW_RESIZING=YES -- the opposite of the label. Until the
    ///     value is inverted per-setting, inverted checkboxes must not be offered.
    static func entries() -> [Entry] {
        SettingsToggleCatalog.entries().compactMap { entry in
            guard entry.isProfile, entry.storesBool, !entry.inverted, entry.key != KEY_ALLOW_TITLE_REPORTING else {
                return nil
            }
            return Entry(key: entry.key, label: entry.label, pathComponents: entry.pathComponents)
        }
    }
}
