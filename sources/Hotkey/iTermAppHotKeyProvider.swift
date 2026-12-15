//
//  iTermAppHotKeyProvider.swift
//  iTerm2SharedARC
//

import AppKit

// Registers the global hotkey that the Keys settings describe (Hotkey,
// HotkeyCode, HotkeyChar and HotkeyModifiers) with the hotkey controller.
// Creating the shared instance registers the stored hotkey, which is how the
// hotkey is registered at launch; the settings call invalidate() after the
// hotkey changes.
@objc(iTermAppHotKeyProvider)
class iTermAppHotKeyProvider: NSObject {
    private static let shared = iTermAppHotKeyProvider()

    // The app hotkey registered with the hotkey controller, or nil when the
    // hotkey is turned off.
    @objc private(set) var appHotKey: iTermAppHotKey?

    // The application delegate calls this at launch only to create the
    // instance, and ignores the result.
    @discardableResult
    @objc class func sharedInstance() -> iTermAppHotKeyProvider {
        return shared
    }

    private override init() {
        super.init()
        invalidate()
    }

    // Removes the registered app hotkey, if any, and registers a new one made
    // from the current settings when the hotkey is turned on.
    @objc func invalidate() {
        it_betaAssert(Thread.isMainThread,
                      "-[iTermAppHotKeyProvider invalidate] changes the hotkey controller's unsynchronized list and registers Carbon hotkeys, which needs the main thread")
        if let appHotKey {
            iTermHotKeyController.sharedInstance()?.remove(appHotKey)
        }

        guard iTermPreferences.bool(forKey: kPreferenceKeyHotkeyEnabled) else {
            appHotKey = nil
            return
        }
        // The modifier flags and the key code are read at the full width of the
        // unsigned types they become. The character is one UTF-16 code unit.
        // Anything can write user defaults, so a stored character that does not
        // fit in 16 bits is reported in beta builds and then keeps its low 16
        // bits.
        let modifiers = NSEvent.ModifierFlags(rawValue: iTermPreferences.unsignedInteger(forKey: kPreferenceKeyHotkeyModifiers))
        let code = iTermPreferences.unsignedInteger(forKey: kPreferenceKeyHotKeyCode)
        let character = it_narrow(iTermPreferences.unsignedInteger(forKey: kPreferenceKeyHotkeyCharacter), to: UInt16.self)
        // String(format:) returns a String backed by the NSString that Foundation
        // formats, which keeps a lone UTF-16 surrogate as one code unit. A String
        // built natively from the character would replace it with U+FFFD.
        let characters = String(format: "%C", character)

        let shortcut = iTermShortcut(keyCode: code,
                                     hasKeyCode: true,
                                     modifiers: modifiers,
                                     characters: characters,
                                     charactersIgnoringModifiers: characters)
        let hotKey = iTermAppHotKey(shortcuts: [shortcut],
                                    hasModifierActivation: false,
                                    modifierActivation: .control)
        appHotKey = hotKey
        iTermHotKeyController.sharedInstance()?.add(hotKey)
    }
}
