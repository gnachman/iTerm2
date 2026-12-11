//
//  KeyBindingsPages.swift
//  iTerm2
//
//  Key bindings in the new Settings window: Profiles › Keys › Key Bindings, with the classic key
//  mapping editor (iTermKeyMappingViewController) hosted in the page.
//

import AppKit

final class ProfilesKeyBindingsPage: SettingsPage {
    static let identifier = "profiles.keyBindings"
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
                    return SettingsHostedEditor(viewController: controller, owner: delegate, alternatesRows: true) { container in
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
                .displayName(LocalizedStringResource("Settings.Search.Keys.ProfileKeyBindings", defaultValue: "Profile key bindings", comment: "Name of a result in Settings search: the list of a profile’s key bindings (Settings › Profiles › Key Bindings)."))
                .searchKeywords(verbatim: ["mapping", "shortcuts", "touch bar", "preset", "xterm", "natural", "terminal.app compatibility", "numeric keypad"])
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

    /// The profile the edit sheet was opened for, while it's up. Its result goes by row to the
    /// profile shown, so it's dropped if that's another one by then (Edit Session followed
    /// another session).
    private var editingGuid: String??

    func keyMappingWillBeginEditing(_ viewController: iTermKeyMappingViewController!) {
        editingGuid = .some(pageContext?.profileIdentifier)
    }

    func keyMappingDidEndEditing(_ viewController: iTermKeyMappingViewController!) {
        editingGuid = nil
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
        if let editingGuid, editingGuid != pageContext?.profileIdentifier {
            DLog("The profile changed while editing a key binding; not changing \(String(describing: pageContext?.profileIdentifier))")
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
                // Gone since it was selected (a dynamic profile reloaded, or a script removed it).
                DLog("Not removing \(keystroke): it isn't in the profile")
                continue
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

/// Settings › Keys › Key Bindings: the leader, how key bindings match keys, and the global key
/// bindings and Touch Bar items, with the classic key mapping editor hosted in the page.
final class KeysKeyBindingsPage: SettingsPage {
    static let identifier = "keys.keyBindings"
    static let title = LocalizedStringResource("Settings.Navigation.Keys.KeyBindings",
                                               defaultValue: "Key Bindings",
                                               comment: "Title of Keys › Key Bindings in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    /// Whether the global key bindings have bindings broken by an old bug, which Repair fixes.
    static let hasBrokenBindings: SettingsStateID = {
        let id = SettingsStateID("keys.keyBindings.broken")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            GlobalKeyMappingDelegate.hasBrokenBindings
        }, changes: [.keyBindingsChanged]))
        return id
    }()

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .row(LocalizedStringResource("Settings.Keys.KeyBindings.Leader",
                                             defaultValue: "Leader:",
                                             comment: "Label of the leader: a keystroke that acts like a modifier in key bindings"),
                     .custom(id: "keys.leader") { _ in LeaderField() }
                        .hasDefaultValue { _ in iTermKeyMappings.leader == nil }
                        .reads(changes: [NSNotification.Name(iTermKeyMappingsLeaderDidChange)])
                        .help(LocalizedStringResource("Settings.Keys.KeyBindings.LeaderHelp",
                                                      defaultValue: "The leader behaves like a modifier key, such as Command or Option, but is a separate keystroke. It can be used in key bindings. For example, if you set the leader to ⌘b then you could bind an action to the two-keystroke sequence “⌘b x”. ⌘b is the recommended leader and that keystroke will not be used for other purposes in the future.",
                                                      comment: "Help explaining the leader key"))),
                .checkbox(LocalizedStringResource("Settings.Keys.KeyBindings.LanguageAgnostic",
                                                  defaultValue: "Interpret key bindings based on physical key, ignoring input language",
                                                  comment: "Checkbox: key bindings match the key pressed, whatever character the input language makes it type"),
                          .languageAgnosticKeyBindings),
                .button(LocalizedStringResource("Settings.Keys.KeyBindings.Repair",
                                                defaultValue: "Repair Broken Bindings",
                                                comment: "Button that fixes key bindings an old bug broke"),
                        id: "keys.keyBindings.repair") { context in
                    GlobalKeyMappingDelegate.repair(window: context.window)
                }
                .visible(when: .state(Self.hasBrokenBindings)),
            ]),
            .section([
                .custom(id: "keys.keyBindings.editor") { _ in
                    let controller = iTermKeyMappingViewController()
                    let delegate = GlobalKeyMappingDelegate()
                    return SettingsHostedEditor(viewController: controller, owner: delegate, alternatesRows: true) { container in
                        controller.delegate = delegate
                        delegate.controller = controller
                        // A view of its own, which it keeps: not the container (a retain cycle).
                        let placeholder = NSView(frame: container.bounds)
                        placeholder.autoresizingMask = [.width, .height]
                        container.addSubview(placeholder)
                        controller.placeholderView = placeholder
                    }
                }
                .searchDocument(LocalizedStringResource("Settings.Search.Keys.GlobalKeyBindings", defaultValue: "Global key bindings", comment: "Name of a result in Settings search: the list of global key bindings (Settings › Keys › Key Bindings)."),
                    verbatimKeywords: ["mapping", "shortcuts", "touch bar", "preset", "xterm", "natural", "terminal.app compatibility", "numeric keypad"])
                .searchDocument(LocalizedStringResource("Settings.Search.Keys.AddTouchBarItem", defaultValue: "Add touch bar item", comment: "Name of a result in Settings search: the button that adds a touch bar item to the global key bindings (Settings › Keys › Key Bindings)."),
                    identifier: "keys.keyBindings.addTouchBarItem")
                .searchDocument(LocalizedStringResource("Settings.Search.Keys.KeyBindingPresets", defaultValue: "Key binding presets", comment: "Name of a result in Settings search: the menu of key binding presets (Settings › Keys › Key Bindings)."),
                    identifier: "keys.keyBindings.presets")
                .searchDocument(LocalizedStringResource("Settings.Search.Keys.TouchBarMitigations", defaultValue: "Touch bar mitigations", comment: "Name of a result in Settings search: what happens when the touch bar’s esc key is pressed: a sound, haptic feedback, or an indicator (Settings › Keys › Key Bindings)."),
                    identifier: "keys.keyBindings.touchBarMitigations",
                    keywords: [
                        LocalizedStringResource("Settings.Search.Keys.HapticEsc", defaultValue: "Haptic feedback for esc key", comment: "One of the touch bar mitigations (Settings › Keys › Key Bindings), so that Settings search finds them by it. Not shown."),
                        LocalizedStringResource("Settings.Search.Keys.ClickEsc", defaultValue: "Key click sound for esc key", comment: "One of the touch bar mitigations (Settings › Keys › Key Bindings), so that Settings search finds them by it. Not shown."),
                        LocalizedStringResource("Settings.Search.Keys.VisualEsc", defaultValue: "Visual indicator for esc key", comment: "One of the touch bar mitigations (Settings › Keys › Key Bindings), so that Settings search finds them by it. Not shown."),
                    ])
                .fillsHeight(minimum: 320),
            ]),
        ]
    }
}

/// The leader, recorded like a hotkey. Stored by iTermKeyMappings, not as a setting.
final class LeaderField: NSView, SettingsFormCustomView, iTermShortcutInputViewDelegate {
    let input = iTermShortcutInputView(frame: NSRect(x: 0, y: 0, width: 215, height: 22))

    init() {
        super.init(frame: .zero)
        input.leaderAllowed = false
        input.purpose = .leader
        input.shortcutDelegate = self
        input.translatesAutoresizingMaskIntoConstraints = false
        input.setAccessibilityLabel(String(localized: "Settings.Keys.KeyBindings.LeaderName",
                                           defaultValue: "Leader",
                                           comment: "VoiceOver name of the field that records the leader keystroke"))
        addSubview(input)
        NSLayoutConstraint.activate([
            input.leadingAnchor.constraint(equalTo: leadingAnchor),
            input.trailingAnchor.constraint(equalTo: trailingAnchor),
            input.topAnchor.constraint(equalTo: topAnchor),
            input.bottomAnchor.constraint(equalTo: bottomAnchor),
            input.widthAnchor.constraint(equalToConstant: 215),
            input.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {
        input.isEnabled = enabled
        // Not while one is being recorded.
        guard window?.firstResponder !== input else {
            return
        }
        input.stringValue = iTermKeyMappings.leader.map { iTermKeystrokeFormatter.string(for: $0) } ?? ""
    }

    func shortcutInputView(_ view: iTermShortcutInputView, didReceiveKeyPress event: NSEvent?) {
        DLog("Set leader from \(String(describing: event))")
        iTermKeyMappings.leader = event.map { iTermKeystroke.withEvent($0) }
    }
}

/// The global key bindings and Touch Bar items for the key mapping editor. From the classic
/// KeysPreferencesViewController's iTermKeyMappingViewControllerDelegate.
final class GlobalKeyMappingDelegate: NSObject, iTermKeyMappingViewControllerDelegate {
    private static let mitigationSuffix = "Global"
    weak var controller: iTermKeyMappingViewController?

    static var hasBrokenBindings: Bool {
        if iTermKeyMappingRepair.isMitigationDisabled(suffix: mitigationSuffix) {
            return false
        }
        let broken = !iTermKeyMappingRepair.corruptedKeyBindings(in: iTermKeyMappings.globalKeyMap() as? [String: Any]).isEmpty
        if !broken {
            // None now: don't look again.
            iTermKeyMappingRepair.setMitigationDisabled(true, suffix: mitigationSuffix)
        }
        return broken
    }

    static func repair(window: NSWindow?) {
        let map = iTermKeyMappings.globalKeyMap() as? [String: Any] ?? [:]
        guard iTermKeyMappingRepair.confirmRepair(keyMappings: map, window: window) else {
            return
        }
        iTermKeyMappings.setGlobalKeyMap(iTermKeyMappingRepair.repairedKeyMappings(map))
        iTermKeyMappingRepair.setMitigationDisabled(true, suffix: mitigationSuffix)
        NotificationCenter.default.post(name: .keyBindingsChanged, object: nil)
    }

    private static func postChange() {
        NotificationCenter.default.post(name: .keyBindingsChanged, object: nil)
    }

    func keyMappingDictionary(_ viewController: iTermKeyMappingViewController!) -> [AnyHashable: Any]! {
        iTermKeyMappings.globalKeyMap()
    }

    func keyMappingSortedKeystrokes(_ viewController: iTermKeyMappingViewController!) -> [iTermKeystroke]! {
        iTermKeyMappings.sortedGlobalKeystrokes()
    }

    func keyMappingSortedTouchbarItems(_ viewController: iTermKeyMappingViewController!) -> [iTermTouchbarItem]! {
        iTermTouchbarMappings.sortedTouchbarItems(in: iTermTouchbarMappings.globalTouchBarMap() as? [String: [AnyHashable: Any]] ?? [:])
    }

    func keyMappingTouchBarItems() -> [AnyHashable: Any]! {
        iTermTouchbarMappings.globalTouchBarMap()
    }

    func keyMappingProfileType(_ viewController: iTermKeyMappingViewController!) -> ProfileType {
        .all
    }

    func keyMapping(_ viewController: iTermKeyMappingViewController!,
                    shouldImport keystrokesThatWillChange: Set<iTermKeystroke>!) -> Bool {
        let inGlobal = iTermKeyMappings.keystrokesInGlobalMapping()
        if !inGlobal.isSubset(of: keystrokesThatWillChange ?? []) {
            guard let replace = viewController.removeBeforeLoading(withTitle: NSLocalizedString(
                "KeysPreferences.RemoveBeforeImporting",
                value: "Remove all key mappings before importing mappings?",
                comment: "Confirmation asking whether to remove existing global key mappings before importing mappings")) else {
                return false
            }
            if replace.boolValue {
                iTermKeyMappings.removeAllGlobalKeyMappings()
            }
        }
        return true
    }

    func keyMapping(_ viewController: iTermKeyMappingViewController!,
                    didChangeItem item: iTermOr<iTermKeystroke, iTermTouchbarItem>!,
                    at index: Int,
                    to action: iTermKeyBindingAction!,
                    isAddition addition: Bool) {
        iTermKeyMappings.suppressNotifications {
            item.whenFirst({ keystroke in
                if Self.anyProfileHasMapping(for: keystroke), !Self.warnAboutPossibleOverride(window: viewController.view.window) {
                    return
                }
                let dict = NSMutableDictionary(dictionary: iTermKeyMappings.globalKeyMap())
                // Importing adds with NSNotFound, which the classic code passed on as -1.
                let row = index == NSNotFound ? -1 : Int32(index)
                iTermKeyMappings.setMappingAt(row, for: keystroke, action: action, createNew: addition, in: dict)
                iTermKeyMappings.setGlobalKeyMap(dict as! [AnyHashable: Any])
            }, second: { touchbarItem in
                let dict = NSMutableDictionary(dictionary: iTermTouchbarMappings.globalTouchBarMap())
                iTermTouchbarMappings.update(dict, for: touchbarItem, action: action)
                iTermTouchbarMappings.setGlobalTouchBarMap(dict as! [AnyHashable: Any])
                Self.maybeExplainHowToEditTouchBarControls()
            })
        }
        Self.postChange()
    }

    func keyMapping(_ viewController: iTermKeyMappingViewController!,
                    remove keystrokes: Set<iTermKeystroke>!,
                    touchbarItems: Set<iTermTouchbarItem>!) {
        iTermKeyMappings.suppressNotifications {
            for keystroke in keystrokes ?? [] {
                guard let index = iTermKeyMappings.sortedGlobalKeystrokes().firstIndex(of: keystroke) else {
                    // Gone since it was selected (a script removed it, say).
                    DLog("Not removing \(keystroke): it isn't in the global key map")
                    continue
                }
                iTermKeyMappings.setGlobalKeyMap(iTermKeyMappings.removeMapping(at: Int32(index), in: iTermKeyMappings.globalKeyMap()) as! [AnyHashable: Any])
            }
            for item in touchbarItems ?? [] {
                iTermTouchbarMappings.remove(item)
            }
        }
        // iTermKeyMappings posts this itself, but iTermTouchbarMappings doesn't.
        Self.postChange()
    }

    func keyMappingPresetNames(_ viewController: iTermKeyMappingViewController!) -> [Any]! {
        iTermPresetKeyMappings.globalPresetNames()
    }

    func keyMapping(_ viewController: iTermKeyMappingViewController!, loadPresetsNamed presetName: String!) {
        let willChange = iTermPresetKeyMappings.keystrokes(inGlobalPreset: presetName)
        let inGlobal = iTermKeyMappings.keystrokesInGlobalMapping()
        var replaceAll = true
        if !inGlobal.isSubset(of: willChange) {
            guard let replace = viewController.removeBeforeLoading(withTitle: NSLocalizedString(
                "KeysPreferences.RemoveBeforeLoadingPreset",
                value: "Remove all key mappings before loading a preset?",
                comment: "Confirmation asking whether to remove existing global key mappings before loading a preset")) else {
                return
            }
            replaceAll = replace.boolValue
        }
        iTermKeyMappings.suppressNotifications {
            iTermPresetKeyMappings.setGlobalKeyMappingsToPreset(presetName, byReplacingAll: replaceAll)
        }
        Self.postChange()
    }

    private static func anyProfileHasMapping(for keystroke: iTermKeystroke) -> Bool {
        (ProfileModel.sharedInstance().bookmarks() ?? []).contains {
            iTermKeyMappings.haveKeyMapping(for: keystroke, inProfile: $0)
        }
    }

    /// A profile's binding for the same keys takes precedence: say so first.
    private static func warnAboutPossibleOverride(window: NSWindow?) -> Bool {
        let selection = iTermWarning.show(
            withTitle: NSLocalizedString("KeysPreferences.PossibleOverrideWarning",
                                         value: "The global keyboard shortcut you have set is overridden by at least one profile. Check your profiles’ keyboard settings if it doesn't work as expected.",
                                         comment: "Warning that a global keyboard shortcut may be overridden by a profile"),
            actions: [iTermLocalizedOK(), iTermLocalizedCancel()],
            identifier: "NeverWarnAboutPossibleOverrides",
            silenceable: .kiTermWarningTypePermanentlySilenceable,
            window: window)
        return selection != .kiTermWarningSelection1
    }

    private static func maybeExplainHowToEditTouchBarControls() {
        guard !iTermUserDefaults.haveExplainedHowToAddTouchbarControls,
              iTermTouchbarMappings.globalTouchBarMap().count == 1 else {
            return
        }
        iTermNotificationController.sharedInstance().notify(
            NSLocalizedString("KeysPreferences.TouchBarItemAddedTitle",
                              value: "Touch Bar Item Added",
                              comment: "Notification title shown after adding a Touch Bar item"),
            withDescription: NSLocalizedString("KeysPreferences.TouchBarItemAddedDescription",
                                               value: "Select View > Customize Touch Bar to enable your new touch bar item.",
                                               comment: "Notification body explaining how to enable a newly added Touch Bar item"))
        iTermUserDefaults.haveExplainedHowToAddTouchbarControls = true
    }
}
