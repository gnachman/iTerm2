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
    ///   - Inverted checkboxes without an uninverted name. The trigger writes the On/Off value
    ///     verbatim to the raw profile key (triggerSideEffectSetSessionSpecificProfileBool stores
    ///     @(value)), so an inverted checkbox is offered only under its name said the way the
    ///     setting is stored (“Disable session-initiated printing”, not “Sessions may initiate
    ///     printing”), where On means what it says.
    static func entries() -> [Entry] {
        SettingsToggleCatalog.entries().compactMap { entry in
            guard entry.isProfile, entry.storesBool, entry.key != KEY_ALLOW_TITLE_REPORTING else {
                return nil
            }
            if entry.inverted {
                guard let label = entry.uninvertedLabel else {
                    return nil
                }
                return Entry(key: entry.key, label: label, pathComponents: entry.pathComponents)
            }
            return Entry(key: entry.key, label: entry.label, pathComponents: entry.pathComponents)
        }.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }
}
