//
//  iTermHotkeyPreferencesModel.swift
//  iTerm2SharedARC
//
//  Created by George Nachman on 7/7/16.
//

import AppKit

// The settings of a profile's hotkey window, as the hotkey window panel edits
// them. The Settings window fills one in from a profile and writes its
// dictionaryValue back into the profile, so the keys and value types of
// dictionaryValue are stored state.
@objc(iTermHotkeyPreferencesModel)
class iTermHotkeyPreferencesModel: NSObject {
    // The primary shortcut, the array of alternate shortcuts and the shortcuts
    // in it are kept, not copied, because the additional hotkeys table edits
    // those same shortcut objects in place.
    @objc var primaryShortcut: iTermShortcut?

    @objc var hasModifierActivation = false
    @objc var modifierActivation: iTermHotKeyModifierActivation = .control

    @objc var autoHide = true
    @objc var showAutoHiddenWindowOnAppActivation = false
    @objc var animate = true
    @objc var floats = false

    // Objective-C sees the alternate shortcuts as this NSArray, held strongly
    // so that the array a caller sets is the array it reads back. Swift code
    // uses alternateShortcuts, which views the same storage as a Swift array.
    @objc(alternateShortcuts) var objcAlternateShortcuts: NSArray?

    @nonobjc var alternateShortcuts: [iTermShortcut]? {
        get {
            guard let array = objcAlternateShortcuts else {
                return nil
            }
            // Only shortcuts are ever stored. Anything else would already have
            // failed in the code that reads the array, so stop here instead.
            guard let shortcuts = array as? [iTermShortcut] else {
                it_fatalError("alternateShortcuts holds an object that is not an iTermShortcut")
            }
            return shortcuts
        }
        set {
            objcAlternateShortcuts = newValue.map { $0 as NSArray }
        }
    }

    // Chosen with the panel's radio buttons.
    @objc var dockPreference: iTermHotKeyDockPreference = .doNotShow

    // Objective-C sees the alternate shortcuts' stored form as an NSArray of
    // dictionaries. Swift code uses alternateShortcutDictionaries.
    @objc(alternateShortcutDictionaries) var objcAlternateShortcutDictionaries: NSArray? {
        get {
            return alternateShortcutDictionaries.map { $0 as NSArray }
        }
        set {
            guard let array = newValue else {
                alternateShortcutDictionaries = nil
                return
            }
            // A value that is not a dictionary cannot make a shortcut, and
            // +[iTermShortcut shortcutWithDictionary:] raises when given one.
            guard let dictionaries = array as? [[AnyHashable: Any]] else {
                it_fatalError("alternateShortcutDictionaries was given an object that is not a dictionary")
            }
            alternateShortcutDictionaries = dictionaries
        }
    }

    // The alternate shortcuts in their stored form. Setting it makes a
    // shortcut from each dictionary and drops those that make none, such as an
    // empty dictionary.
    @nonobjc var alternateShortcutDictionaries: [[AnyHashable: Any]]? {
        get {
            return alternateShortcuts?.map { $0.dictionaryValue }
        }
        set {
            alternateShortcuts = newValue?.compactMap { iTermShortcut(dictionary: $0) }
        }
    }

    // True when anything can open the hotkey window: an assigned primary
    // shortcut, a double-tapped modifier, or an assigned alternate shortcut.
    @objc var hotKeyAssigned: Bool {
        let hasAlternate = alternateShortcuts?.contains { $0.isAssigned } ?? false
        return (primaryShortcut?.isAssigned ?? false) || hasModifierActivation || hasAlternate
    }

    // The profile's hotkey settings. The enums and the modifier flags are
    // stored by their raw values, because an imported enum or option set put
    // in a [String: Any] bridges to Objective-C as an opaque object rather
    // than an NSNumber, and a profile must remain a property list.
    @objc var dictionaryValue: [String: Any] {
        return [KEY_HAS_HOTKEY: hotKeyAssigned,
                KEY_HOTKEY_ACTIVATE_WITH_MODIFIER: hasModifierActivation,
                KEY_HOTKEY_MODIFIER_ACTIVATION: modifierActivation.rawValue,
                KEY_HOTKEY_KEY_CODE: primaryShortcut?.keyCode ?? 0,
                KEY_HOTKEY_CHARACTERS: primaryShortcut?.characters ?? "",
                KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS: primaryShortcut?.charactersIgnoringModifiers ?? "",
                KEY_HOTKEY_MODIFIER_FLAGS: primaryShortcut?.modifiers.rawValue ?? 0,
                KEY_HOTKEY_AUTOHIDE: autoHide,
                KEY_HOTKEY_REOPEN_ON_ACTIVATION: showAutoHiddenWindowOnAppActivation,
                KEY_HOTKEY_ANIMATE: animate,
                KEY_HOTKEY_FLOAT: floats,
                KEY_HOTKEY_DOCK_CLICK_ACTION: dockPreference.rawValue,
                KEY_HOTKEY_ALTERNATE_SHORTCUTS: alternateShortcutDictionaries ?? []]
    }
}
