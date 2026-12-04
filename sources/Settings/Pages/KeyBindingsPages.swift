//
//  KeyBindingsPages.swift
//  iTerm2
//
//  Key bindings in the new Settings window: Profiles › Keys › Key Bindings, with the classic key
//  mapping editor (iTermKeyMappingViewController) hosted in the page.
//

import AppKit

final class ProfilesKeyBindingsPage: SettingsPage {
    static let identifier = "profiles.keys.keyBindings"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Keys.KeyBindings",
                                               defaultValue: "Key Bindings",
                                               comment: "Title of Profiles › Keys › Key Bindings in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    static let setting = SettingReference(scope: .profile, name: KEY_KEYBOARD_MAP)

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .custom(id: "profiles.keyBindings.editor", edits: [Self.setting]) { context in
                    let controller = iTermKeyMappingViewController()
                    let delegate = ProfileKeyMappingDelegate(context: context)
                    var shown: (guid: String?, mappings: NSDictionary?)?
                    return SettingsHostedEditor(viewController: controller, owner: delegate) { container in
                        controller.delegate = delegate
                        // Installs its view in a view of its own, which it keeps: not the
                        // container, which keeps it (a retain cycle).
                        let placeholder = NSView(frame: container.bounds)
                        placeholder.autoresizingMask = [.width, .height]
                        container.addSubview(placeholder)
                        controller.placeholderView = placeholder
                        // Profiles have no Touch Bar items of their own.
                        controller.hideAddTouchBarItem()
                    } refresh: { context in
                        // Another profile, or its bindings changed elsewhere (another window, a
                        // script, undo).
                        let now = ((context as? PageContext)?.profileIdentifier,
                                   context.value(of: Self.setting) as? NSDictionary)
                        if shown?.guid != now.0 || shown?.mappings != now.1 {
                            shown = now
                            controller.reloadData()
                        }
                    }
                }
                .fillsHeight(minimum: 320),
            ]),
        ]
    }
}

/// The profile's key bindings for the key mapping editor, read from and written to the profile
/// the page edits (in its model, so Edit Session edits the session's profile). From the classic
/// ProfilesKeysPreferencesViewController's iTermKeyMappingViewControllerDelegate.
final class ProfileKeyMappingDelegate: NSObject, iTermKeyMappingViewControllerDelegate {
    private weak var context: SettingsNodeContext?

    init(context: SettingsNodeContext) {
        self.context = context
    }

    private var pageContext: PageContext? { context as? PageContext }

    private var profile: [AnyHashable: Any]? {
        guard let pageContext, let guid = pageContext.profileIdentifier else {
            return nil
        }
        return pageContext.profileModel.bookmark(withGuid: guid)
    }

    /// Stores the profile's changed bindings as the page stores settings (with its warning for a
    /// dynamic profile), and tells everyone.
    private func save(_ profile: [AnyHashable: Any]) {
        guard let context else {
            return
        }
        DLog("Save key bindings")
        context.setProfileSettings([ProfilesKeyBindingsPage.setting: profile[KEY_KEYBOARD_MAP]])
        NotificationCenter.default.post(name: .keyBindingsChanged, object: nil)
    }

    func keyMappingDictionary(_ viewController: iTermKeyMappingViewController!) -> [AnyHashable: Any]! {
        profile.map { iTermKeyMappings.keyMappings(forProfile: $0) } ?? nil
    }

    func keyMappingSortedKeystrokes(_ viewController: iTermKeyMappingViewController!) -> [iTermKeystroke]! {
        profile.map { iTermKeyMappings.sortedKeystrokes(forProfile: $0) } ?? nil
    }

    func keyMappingSortedTouchbarItems(_ viewController: iTermKeyMappingViewController!) -> [iTermTouchbarItem]! {
        nil
    }

    func keyMappingTouchBarItems() -> [AnyHashable: Any]! {
        nil
    }

    func keyMapping(_ viewController: iTermKeyMappingViewController!,
                    shouldImport keystrokesThatWillChange: Set<iTermKeystroke>!) -> Bool {
        guard let profile else {
            return false
        }
        let inProfile = iTermKeyMappings.keystrokesInKeyMappings(inProfile: profile)
        if !inProfile.isSubset(of: keystrokesThatWillChange ?? []) {
            guard let replace = viewController.removeBeforeLoading(withTitle: NSLocalizedString(
                "ProfilesKeys.RemoveBeforeImporting",
                value: "Remove all key mappings before importing mappings?",
                comment: "Confirmation asking whether to remove existing key mappings in this profile before importing mappings")) else {
                return false
            }
            if replace.boolValue {
                let dict = NSMutableDictionary(dictionary: profile)
                iTermKeyMappings.removeAllMappings(inProfile: dict)
                save(dict as! [AnyHashable: Any])
            }
        }
        return true
    }

    func keyMappingProfileType(_ viewController: iTermKeyMappingViewController!) -> ProfileType {
        (profile as NSDictionary?)?.profileType ?? .terminal
    }

    func keyMapping(_ viewController: iTermKeyMappingViewController!,
                    didChangeItem item: iTermOr<iTermKeystroke, iTermTouchbarItem>!,
                    at index: Int,
                    to action: iTermKeyBindingAction!,
                    isAddition addition: Bool) {
        // The profile can go (a dynamic profile reloaded) while the edit sheet is open.
        guard let profile else {
            DLog("No profile to change a key binding in")
            return
        }
        var keystroke: iTermKeystroke?
        item.whenFirst({ keystroke = $0 }, second: { _ in })
        guard let keystroke else {
            return
        }
        if iTermKeyMappings.haveGlobalKeyMapping(for: keystroke), !warnAboutOverride(window: viewController.view.window) {
            return
        }
        let dict = NSMutableDictionary(dictionary: profile)
        // Importing adds with NSNotFound, which the classic code passed on as -1.
        let row = index == NSNotFound ? -1 : Int32(index)
        iTermKeyMappings.setMappingAt(row, for: keystroke, action: action, createNew: addition, inProfile: dict)
        save(dict as! [AnyHashable: Any])
    }

    func keyMapping(_ viewController: iTermKeyMappingViewController!,
                    remove keystrokes: Set<iTermKeystroke>!,
                    touchbarItems: Set<iTermTouchbarItem>!) {
        guard let profile else {
            DLog("No profile to remove key bindings from")
            return
        }
        let dict = NSMutableDictionary(dictionary: profile)
        for keystroke in keystrokes ?? [] {
            let sorted = iTermKeyMappings.sortedKeystrokes(forProfile: dict as! [AnyHashable: Any])
            guard let index = sorted.firstIndex(of: keystroke) else {
                it_fatalError("Removing a key binding that isn't in the profile")
            }
            iTermKeyMappings.removeMapping(at: Int32(index), fromProfile: dict)
        }
        // Profiles have no Touch Bar items of their own.
        save(dict as! [AnyHashable: Any])
    }

    func keyMappingPresetNames(_ viewController: iTermKeyMappingViewController!) -> [Any]! {
        iTermPresetKeyMappings.presetKeyMappingsNames()
    }

    func keyMapping(_ viewController: iTermKeyMappingViewController!, loadPresetsNamed presetName: String!) {
        guard let profile else {
            DLog("No profile to load a preset into")
            return
        }
        let willChange = iTermPresetKeyMappings.keystrokesInKeyMappingPreset(withName: presetName)
        let inProfile = iTermKeyMappings.keystrokesInKeyMappings(inProfile: profile)
        var replaceAll = false
        if !inProfile.isSubset(of: willChange) {
            guard let replace = viewController.removeBeforeLoading(withTitle: NSLocalizedString(
                "ProfilesKeys.RemoveBeforeLoadingPreset",
                value: "Remove all key mappings before loading a preset?",
                comment: "Confirmation asking whether to remove existing key mappings in this profile before loading a preset")) else {
                return
            }
            replaceAll = replace.boolValue
        }
        let updated = iTermPresetKeyMappings.profile(byLoadingPresetNamed: presetName, intoProfile: profile, byReplacingAll: replaceAll)
        save(updated)
    }

    /// A profile's binding takes precedence over a global one for the same keys: say so first.
    private func warnAboutOverride(window: NSWindow?) -> Bool {
        let selection = iTermWarning.show(
            withTitle: NSLocalizedString("ProfilesKeys.OverrideWarning",
                                         value: "The keyboard shortcut you have set for this profile will take precedence over an existing shortcut for the same key combination in a global shortcut.",
                                         comment: "Warning shown when a profile shortcut overrides a global shortcut"),
            actions: [iTermLocalizedOK(), iTermLocalizedCancel()],
            identifier: "NeverWarnAboutOverrides",
            silenceable: .kiTermWarningTypePermanentlySilenceable,
            window: window)
        return selection != .kiTermWarningSelection1
    }
}
