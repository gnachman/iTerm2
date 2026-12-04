//
//  ProfilesKeysGeneralViews.swift
//  iTerm2
//
//  The parts of Settings › Profiles › Keys › General that aren't plain controls: settings stored
//  as key bindings, the hotkey window's sheet, and a link to documentation.
//

import AppKit

/// Settings stored in the profile's key bindings: whether delete sends ^H, removing bindings that
/// conflict with CSI u, and repairing bindings an old bug damaged.
enum ProfileKeyMappingSettings {
    static let keyMappings = SettingReference(scope: .profile, name: KEY_KEYBOARD_MAP)

    static func deleteSendsControlH(_ mappings: [AnyHashable: Any]?) -> Bool {
        let action = iTermKeyMappings.localAction(for: iTermKeystroke.backspace(), keyMappings: mappings)
        return action?.keyAction == KEY_ACTION.ACTION_SEND_C_H_BACKSPACE
    }

    /// Edits a copy of the profile's bindings, then stores them (posting that key bindings
    /// changed, for the key binding lists).
    private static func editMappings(in context: SettingsNodeContext, _ edit: (NSMutableDictionary) -> Void) {
        guard let page = context as? PageContext,
              let guid = page.profileIdentifier,
              let profile = page.profileModel.bookmark(withGuid: guid) else {
            return
        }
        let mutable = NSMutableDictionary(dictionary: profile)
        edit(mutable)
        context.set(mutable[KEY_KEYBOARD_MAP], for: keyMappings)
        NotificationCenter.default.post(name: .keyBindingsChanged, object: nil)
    }

    static func setDeleteSendsControlH(_ on: Bool, in context: SettingsNodeContext) {
        DLog("Delete sends ^H: \(on)")
        editMappings(in: context) { profile in
            if on {
                guard let action = iTermKeyBindingAction.withAction(KEY_ACTION.ACTION_SEND_C_H_BACKSPACE,
                                                                    parameter: "",
                                                                    escaping: .common,
                                                                    applyMode: .currentSession) else {
                    return
                }
                iTermKeyMappings.setMappingAt(0, for: iTermKeystroke.backspace(), action: action,
                                              createNew: true, inProfile: profile)
            } else {
                iTermKeyMappings.remove(iTermKeystroke.backspace(), fromProfile: profile)
            }
        }
    }

    /// Bindings from presets that CSI u reports differently, so they no longer do what they say.
    static func bindingsIncompatibleWithCSIu(profile: [AnyHashable: Any]) -> [iTermTuple<iTermKeystroke, iTermKeyBindingAction>] {
        let inProfile = Set(iTermKeyMappings.tuplesOfActions(inProfile: profile).compactMap {
            $0.firstObject?.keystrokeWithoutVirtualKeyCode()
        })
        return iTermPresetKeyMappings.keystrokeTuplesInAllPresets().filter { tuple in
            guard let keystroke = tuple.firstObject?.keystrokeWithoutVirtualKeyCode() else {
                return false
            }
            return inProfile.contains(keystroke)
        }
    }

    /// Turning on CSI u: offers to remove preset bindings that conflict with it.
    static func offerToRemoveIncompatibleBindings(in context: SettingsNodeContext) {
        guard let page = context as? PageContext,
              let guid = page.profileIdentifier,
              let profile = page.profileModel.bookmark(withGuid: guid) else {
            return
        }
        let incompatible = bindingsIncompatibleWithCSIu(profile: profile)
        guard !incompatible.isEmpty else {
            return
        }
        // Localization unneeded: a keystroke and its action, as the key binding list shows them.
        let descriptions = incompatible.compactMap { tuple -> String? in
            guard let keystroke = tuple.firstObject, let action = tuple.secondObject else {
                return nil
            }
            return iTermKeystrokeFormatter.string(for: keystroke) + "\t" + action.displayName
        }
        guard let accessory = iTermScrollingDisclosableView(frame: .zero,
                                                            prompt: String(localized: "Settings.Profiles.Keys.ShowIncompatibleBindings",
                                                                           defaultValue: "Show incompatible key bindings",
                                                                           comment: "Disclosure that shows the key bindings that conflict with CSI u"),
                                                            message: descriptions.joined(separator: "\n"),
                                                            maximumHeight: 150) else {
            return
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = [NSTextTab(textAlignment: .left, location: 100)]
        if let storage = accessory.textView.textStorage {
            storage.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: storage.length))
        }
        accessory.frame = NSRect(origin: .zero, size: accessory.intrinsicContentSize)
        let warning = iTermWarning()
        warning.title = String(localized: "Settings.Profiles.Keys.RemoveIncompatible",
                               defaultValue: "This profile has some key bindings from a preset that conflict with CSI u. Remove them?",
                               comment: "Asks whether to remove preset key bindings that conflict with CSI u")
        warning.heading = String(localized: "Settings.Profiles.Keys.RemoveIncompatibleHeading",
                                 defaultValue: "Remove Incompatible Key Bindings?",
                                 comment: "Heading of the question about removing key bindings that conflict with CSI u")
        warning.accessory = accessory
        warning.warningActions = [
            iTermWarningAction(label: iTermLocalizedRemove()) { _ in
                DLog("Remove \(incompatible.count) bindings that conflict with CSI u")
                editMappings(in: context) { mutable in
                    for tuple in incompatible {
                        guard let keystroke = tuple.firstObject else {
                            continue
                        }
                        let index = iTermKeyMappings.sortedKeystrokes(forProfile: mutable as! [AnyHashable: Any]).firstIndex(of: keystroke)
                        if let index {
                            iTermKeyMappings.removeMapping(at: Int32(index), fromProfile: mutable)
                        }
                    }
                }
            },
            iTermWarningAction(label: iTermLocalizedCancel()) { _ in },
        ]
        warning.warningType = .kiTermWarningTypePersistent
        warning.window = context.window
        warning.runModal()
    }

    /// Whether the shared profile's bindings have ones an old bug damaged.
    static func needsRepair(_ context: SettingsConditionContext) -> Bool {
        guard let page = context as? PageContext,
              page.profileModel === ProfileModel.sharedInstance(),
              let guid = page.profileIdentifier,
              !iTermKeyMappingRepair.isMitigationDisabled(suffix: guid) else {
            return false
        }
        let mappings = page.profileModel.bookmark(withGuid: guid)?[KEY_KEYBOARD_MAP] as? [String: Any]
        return !iTermKeyMappingRepair.corruptedKeyBindings(in: mappings).isEmpty
    }

    static func repair(in context: SettingsNodeContext) {
        guard let page = context as? PageContext,
              let guid = page.profileIdentifier,
              let mappings = page.profileModel.bookmark(withGuid: guid)?[KEY_KEYBOARD_MAP] as? [String: Any],
              iTermKeyMappingRepair.confirmRepair(keyMappings: mappings, window: context.window) else {
            return
        }
        DLog("Repair key bindings of \(guid)")
        // Before storing, so the button hides when the page refreshes.
        iTermKeyMappingRepair.setMitigationDisabled(true, suffix: guid)
        context.set(iTermKeyMappingRepair.repairedKeyMappings(mappings), for: keyMappings)
        NotificationCenter.default.post(name: .keyBindingsChanged, object: nil)
    }
}

/// A button that opens a web page, such as documentation.
final class SettingsLinkButton: NSView, SettingsFormCustomView {
    private let button = NSButton()
    private let url: URL

    /// `indent` lines it up with something above, such as a checkbox's title.
    init(title: String, url: URL, indent: CGFloat = 0) {
        self.url = url
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        button.translatesAutoresizingMaskIntoConstraints = false
        button.isBordered = false
        button.title = title
        button.contentTintColor = .linkColor
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.target = self
        button.action = #selector(open(_:))
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: indent),
            button.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        it_fatalError("init(coder:) has not been implemented")
    }

    func refresh(in context: SettingsNodeContext, enabled: Bool) {}

    @objc private func open(_ sender: Any?) {
        NSWorkspace.shared.it_open(url, target: nil, style: .tab, window: window)
    }
}

/// The hotkey window's settings, in the classic sheet.
enum HotkeyWindowConfiguration {
    static let edited: [SettingReference] = [
        KEY_HAS_HOTKEY, KEY_HOTKEY_KEY_CODE, KEY_HOTKEY_CHARACTERS, KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS,
        KEY_HOTKEY_MODIFIER_FLAGS, KEY_HOTKEY_AUTOHIDE, KEY_HOTKEY_REOPEN_ON_ACTIVATION, KEY_HOTKEY_ANIMATE,
        KEY_HOTKEY_FLOAT, KEY_HOTKEY_DOCK_CLICK_ACTION, KEY_HOTKEY_ACTIVATE_WITH_MODIFIER,
        KEY_HOTKEY_MODIFIER_ACTIVATION, KEY_HOTKEY_ALTERNATE_SHORTCUTS,
    ].map { SettingReference(scope: .profile, name: $0) }

    static func begin(in context: SettingsNodeContext) {
        // One sheet at a time in a window. (The sheet's completion keeps its controller, so
        // nothing global can be left behind if the window closes with the sheet up.)
        guard let window = context.window,
              window.attachedSheet == nil,
              let page = context as? PageContext,
              let guid = page.profileIdentifier,
              let profile = page.profileModel.bookmark(withGuid: guid) else {
            DLog("Can't configure the hotkey window now")
            return
        }
        func value(_ key: String) -> Any? {
            context.value(of: SettingReference(scope: .profile, name: key))
        }
        func uint(_ key: String) -> UInt {
            UInt(SettingsValueConversion.convert(value(key), to: Int.self) ?? 0)
        }
        func bool(_ key: String) -> Bool {
            (value(key) as? Bool) ?? false
        }
        let model = iTermHotkeyPreferencesModel()
        model.hasModifierActivation = bool(KEY_HOTKEY_ACTIVATE_WITH_MODIFIER)
        model.modifierActivation = iTermHotKeyModifierActivation(rawValue: uint(KEY_HOTKEY_MODIFIER_ACTIVATION)) ?? .control
        model.primaryShortcut = iTermShortcut(keyCode: uint(KEY_HOTKEY_KEY_CODE),
                                              hasKeyCode: true,
                                              modifiers: NSEvent.ModifierFlags(rawValue: uint(KEY_HOTKEY_MODIFIER_FLAGS)),
                                              characters: value(KEY_HOTKEY_CHARACTERS) as? String ?? "",
                                              charactersIgnoringModifiers: value(KEY_HOTKEY_CHARACTERS_IGNORING_MODIFIERS) as? String ?? "")
        model.autoHide = bool(KEY_HOTKEY_AUTOHIDE)
        model.showAutoHiddenWindowOnAppActivation = bool(KEY_HOTKEY_REOPEN_ON_ACTIVATION)
        model.animate = bool(KEY_HOTKEY_ANIMATE)
        model.floats = bool(KEY_HOTKEY_FLOAT)
        model.dockPreference = iTermHotKeyDockPreference(rawValue: uint(KEY_HOTKEY_DOCK_CLICK_ACTION)) ?? .doNotShow
        model.alternateShortcutDictionaries = value(KEY_HOTKEY_ALTERNATE_SHORTCUTS) as? [[AnyHashable: Any]] ?? []

        let controller = iTermHotkeyPreferencesWindowController()
        controller.descriptorsInUseByOtherProfiles = iTermHotKeyController.sharedInstance()?.descriptors(forProfileHotKeysExcept: profile) ?? []
        controller.model = model
        guard let sheet = controller.window else {
            return
        }
        // By guid, not the profile shown, which can change while the sheet is up (Edit Session
        // follows the current session).
        let profileModel = page.profileModel
        window.beginSheet(sheet) { response in
            withExtendedLifetime(controller) {}
            guard response == .OK, let current = profileModel.bookmark(withGuid: guid) else {
                return
            }
            DLog("Store the hotkey window's settings in \(guid)")
            iTermProfilePreferences.setObjectsFrom(model.dictionaryValue, removingKeys: [], inProfile: current, model: profileModel)
        }
    }
}
