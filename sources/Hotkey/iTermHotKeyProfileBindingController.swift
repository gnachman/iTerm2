import Foundation

// Keeps the hotkeys of profiles that have a hotkey window registered with the
// shared hotkey controller, in step with the profiles as they change. The
// application delegate creates the shared instance at launch, and the profile
// manager asks it to refresh once the profiles are loaded.
@objc(iTermHotKeyProfileBindingController)
class iTermHotKeyProfileBindingController: NSObject {
    private static let instance = iTermHotKeyProfileBindingController()

    // The hotkey registered for each profile, by the profile's GUID.
    private var guidToHotKeyMap = [String: iTermProfileHotKey]()

    @objc(sharedInstance)
    static func sharedInstance() -> iTermHotKeyProfileBindingController {
        return instance
    }

    override init() {
        super.init()
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(reloadProfiles(_:)),
                                               name: NSNotification.Name(kReloadAllProfiles),
                                               object: nil)
        NotificationCenter.default.addObserver(self,
                                               selector: #selector(reloadProfiles(_:)),
                                               name: .reloadAddressBook,
                                               object: nil)
        refresh()
    }

    // Registers the hotkey of each profile that has one and is not registered
    // yet, updates the hotkeys already registered, and unregisters those of
    // profiles that no longer have a hotkey or no longer exist.
    @objc
    func refresh() {
        var guidsOfProfileHotKeys = Set(guidToHotKeyMap.keys)

        for profile in ProfileModel.sharedInstance()?.bookmarks() ?? [] {
            guard let guid = iTermProfilePreferences.string(forKey: KEY_GUID, inProfile: profile) else {
                // A profile without a GUID can't be registered for a hotkey.
                continue
            }
            guidsOfProfileHotKeys.remove(guid)
            let hasHotKey = iTermProfilePreferences.bool(forKey: KEY_HAS_HOTKEY, inProfile: profile)
            let isRegistered = guidToHotKeyMap[guid] != nil

            // A profile whose hotkey changed is updated in place. A profile
            // that no longer has a hotkey is unregistered and stays that way.
            switch (hasHotKey, isRegistered) {
            case (true, false):
                registerHotKeys(forProfile: profile)
            case (false, true):
                unregisterHotKeys(forProfileWithGuid: guid)
            case (true, true):
                updateRegistration(forProfile: profile)
            case (false, false):
                break
            }
        }

        // What is left belongs to profiles that were removed.
        for guid in guidsOfProfileHotKeys {
            unregisterHotKeys(forProfileWithGuid: guid)
        }
    }

    // MARK: - Private

    // The modifier whose double tap activates a profile's hotkey window.
    private static func modifierActivation(inProfile profile: [AnyHashable: Any]) -> iTermHotKeyModifierActivation {
        let rawValue = iTermProfilePreferences.unsignedInteger(forKey: KEY_HOTKEY_MODIFIER_ACTIVATION,
                                                               inProfile: profile)
        // An imported NS_ENUM accepts every raw value, so the fallback is never used.
        return iTermHotKeyModifierActivation(rawValue: rawValue) ?? .control
    }

    // Whether the profile itself stores that a double tap activates its window.
    // This reads the profile's own value, not the setting through
    // iTermProfilePreferences: a missing value counts as off, as does any value
    // that is neither a number nor a string.
    private static func profileSaysDoubleTapActivates(_ profile: [AnyHashable: Any]) -> Bool {
        let value = profile[KEY_HOTKEY_ACTIVATE_WITH_MODIFIER]
        if let number = value as? NSNumber {
            return number.boolValue
        }
        if let string = value as? NSString {
            return string.boolValue
        }
        return false
    }

    @objc(registerHotKeysForProfile:)
    private func registerHotKeys(forProfile profile: [AnyHashable: Any]) {
        // -refresh registers only profiles that have a GUID.
        guard let guid = iTermProfilePreferences.string(forKey: KEY_GUID, inProfile: profile) else {
            return
        }
        let name = profile[KEY_NAME] ?? "(null)"
        RLog("Register hotkey for guid \(guid) (\(redacted: name, or: "[name]"))")

        let hasModifierActivation = iTermProfilePreferences.bool(forKey: KEY_HOTKEY_ACTIVATE_WITH_MODIFIER,
                                                                 inProfile: profile)
        let modifierActivation = Self.modifierActivation(inProfile: profile)
        let shortcuts = iTermShortcut.shortcuts(forProfile: profile)
        if shortcuts?.isEmpty ?? true {
            RLog("None of the shortcuts in profile \(redacted: name, or: "[name]") are assigned")

            // A double tap of a modifier can activate the window without any shortcut.
            guard Self.profileSaysDoubleTapActivates(profile) else {
                DLog("Double-tap of modifier not enabled either")
                return
            }
            DLog("Double-tap of modifier IS enabled")
        }

        let newHotKey: iTermProfileHotKey? = iTermProfileHotKey(shortcuts: shortcuts,
                                                                hasModifierActivation: hasModifierActivation,
                                                                modifierActivation: modifierActivation,
                                                                profile: profile)
        guard let hotKey = newHotKey else {
            return
        }
        RLog("Registered \(hotKey)")
        guidToHotKeyMap[guid] = hotKey
        iTermHotKeyController.sharedInstance()?.add(hotKey)
    }

    @objc(unregisterHotKeysForProfileWithGuid:)
    private func unregisterHotKeys(forProfileWithGuid guid: String) {
        NSLog("Unregister for guid %@", guid)
        guard let hotKey = guidToHotKeyMap[guid] else {
            return
        }
        NSLog("Unregistering %@", hotKey)
        iTermHotKeyController.sharedInstance()?.remove(hotKey)
        guidToHotKeyMap.removeValue(forKey: guid)
    }

    @objc(updateRegistrationForProfile:)
    private func updateRegistration(forProfile profile: [AnyHashable: Any]) {
        let hotKey = iTermProfilePreferences.string(forKey: KEY_GUID, inProfile: profile).flatMap { guidToHotKeyMap[$0] }
        let hasModifierActivation = iTermProfilePreferences.bool(forKey: KEY_HOTKEY_ACTIVATE_WITH_MODIFIER,
                                                                 inProfile: profile)
        let modifierActivation = Self.modifierActivation(inProfile: profile)

        // Update the shortcuts and the double tap, which registers them again.
        RLog("Update registration for \(hotKey.map { "\($0)" } ?? "(null)")")
        hotKey?.setShortcuts(iTermShortcut.shortcuts(forProfile: profile),
                             hasModifierActivation: hasModifierActivation,
                             modifierActivation: modifierActivation)
    }

    // MARK: - Notifications

    @objc(reloadProfiles:)
    private func reloadProfiles(_ notification: Notification) {
        refresh()
    }
}
