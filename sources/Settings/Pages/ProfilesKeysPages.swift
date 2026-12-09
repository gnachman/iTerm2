//
//  ProfilesKeysPages.swift
//  iTerm2
//
//  Settings › Profiles › Modifier Keys, Key Reporting and Hotkey, in the new Settings window.
//  (The classic window has all of these in its Keys pane, ProfilesKeysPreferencesViewController,
//  with the hotkey window's settings in a sheet.)
//

import AppKit

final class ProfilesModifierKeysPage: SettingsPage {
    static let identifier = "profiles.modifierKeys"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.ModifierKeys",
                                               defaultValue: "Modifier Keys",
                                               comment: "Title of Profiles › Modifier Keys (what option, control, command and fn do) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [optionKeys, otherModifiers]
    }

    // MARK: - Option keys

    private var optionKeys: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Keys.OptionKeys",
                                         defaultValue: "Option Keys",
                                         comment: "Header of settings about what the option keys send"), [
            optionKey(LocalizedStringResource("Settings.Profiles.Keys.LeftOption",
                                              defaultValue: "Left Option (⌥) key:",
                                              comment: "Label for what the left option key sends"),
                      .optionKeySends, changeable: .leftOptionKeyChangeable,
                      changeableName: LocalizedStringResource("Settings.Profiles.Keys.AppsCanChangeLeftOption",
                                                              defaultValue: "Apps can change what the left option key sends",
                                                              comment: "VoiceOver name of the “Apps can change this” checkbox under the left option key")),
            optionKey(LocalizedStringResource("Settings.Profiles.Keys.RightOption",
                                              defaultValue: "Right Option (⌥) key:",
                                              comment: "Label for what the right option key sends"),
                      .rightOptionKeySends, changeable: .rightOptionKeyChangeable,
                      changeableName: LocalizedStringResource("Settings.Profiles.Keys.AppsCanChangeRightOption",
                                                              defaultValue: "Apps can change what the right option key sends",
                                                              comment: "VoiceOver name of the “Apps can change this” checkbox under the right option key")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Keys.TreatOptionAsAlt",
                                              defaultValue: "Treat ⌥ as Alt for special keys like arrows",
                                              comment: "Checkbox: when reporting keys like arrows, the option key counts as Alt rather than Meta"),
                      .treatOptionAsAlt)
                .help(LocalizedStringResource("Settings.Profiles.Keys.TreatOptionAsAltHelp",
                                                 defaultValue: "In most key reporting modes, when reporting special keys like arrows, the ⌥ key may act as either Meta or Alt. Prior to version 3.5.6, iTerm2 used Meta. The default changed to Alt because some programs like Emacs expect it.",
                                                 comment: "Help for the treat option as Alt checkbox")),
        ])
    }

    /// What an option key sends, and whether apps may change it.
    private func optionKey(_ title: LocalizedStringResource, _ key: ProfileKey<Int>,
                           changeable: ProfileKey<Bool>, changeableName: LocalizedStringResource) -> SettingsNode {
        .row(title,
             .popup(key, [
                .item(LocalizedStringResource("Settings.Profiles.Keys.OptionNormal",
                                              defaultValue: "Normal",
                                              comment: "What an option key sends: what the keyboard layout makes it type"),
                      tag: Int(iTermOptionKeyBehavior.OPT_NORMAL.rawValue)),
                .item(LocalizedStringResource("Settings.Profiles.Keys.OptionMeta",
                                              defaultValue: "Set High Bit (Not Recommended)",
                                              comment: "What an option key sends: Meta, setting the character's high bit"),
                      tag: Int(iTermOptionKeyBehavior.OPT_META.rawValue)),
                // Localization unneeded: the name of the convention.
                .item(verbatim: "Esc+", tag: Int(iTermOptionKeyBehavior.OPT_ESC.rawValue)),
             ])
             // Warned before it's stored, as the classic pane does.
             .willChange { context, value in
                 if SettingsValueConversion.convert(value, to: Int.self) == Int(iTermOptionKeyBehavior.OPT_META.rawValue) {
                     Self.warnAboutMeta(context)
                 }
                 return true
             }
             .refinedBy(enabledWhen: .always, [
                .checkbox(LocalizedStringResource("Settings.Profiles.Keys.AppsCanChangeOption",
                                                  defaultValue: "Apps can change this",
                                                  comment: "Checkbox under an option key's setting: apps may change what it sends"),
                          changeable)
                    .toolTip(LocalizedStringResource("Settings.Profiles.Keys.AppsCanChangeOptionToolTip",
                                                     defaultValue: "When enabled, apps can cause this option key to send Esc+ using DECSET 1036. Note that on some external keyboards left and right option keys are swapped.",
                                                     comment: "Tooltip of the checkbox under the left or right option key’s setting. Esc+ is a choice of what the key sends; DECSET 1036 is a control sequence."))
                    // Both say “Apps can change this”; VoiceOver and the setting pickers say
                    // which key.
                    .accessibilityName(changeableName),
             ]))
    }

    private static func warnAboutMeta(_ context: SettingsNodeContext) {
        iTermWarning.show(withTitle: String(localized: "Settings.Profiles.Keys.MetaWarning",
                                            defaultValue: "You have chosen to have an option key act as Meta. This option is useful for backward compatibility with older systems. The “Esc+” option is recommended for most users.",
                                            comment: "Shown when an option key is set to act as Meta"),
                          actions: [iTermLocalizedOK()],
                          identifier: "NeverWarnAboutMeta",
                          silenceable: .kiTermWarningTypePermanentlySilenceable,
                          window: context.window)
    }

    // MARK: - Other modifiers

    private var otherModifiers: SettingsNode {
        let help = LocalizedStringResource("Settings.Profiles.Keys.ExtendedModifiersHelp",
                                              defaultValue: "Some key reporting modes support additional modifiers of Hyper, Meta, and Super. A key mapped to one of them works normally when the current key reporting mode doesn’t support extended modifiers. Refer to the manuals for individual applications to see if they support these modifiers and how to configure them.",
                                              comment: "Help for the settings that make control, command or fn act as Hyper, Meta or Super")
        // Each row's title is bold while its key is pressed, so it's clear which key it's for.
        func row(_ title: LocalizedStringResource, _ key: ProfileKey<Int>,
                 pressed: @escaping (NSEvent.ModifierFlags) -> Bool) -> SettingsNode {
            .row(title, .popup(key, Self.extendedModifiers).titleBold(whilePressed: pressed))
        }
        func both(_ flags: NSEvent.ModifierFlags) -> (NSEvent.ModifierFlags) -> Bool {
            { $0.contains(flags) }
        }
        return .section(LocalizedStringResource("Settings.Profiles.Keys.OtherModifiers",
                                                defaultValue: "Other Modifiers",
                                                comment: "Header of settings that make control, command or fn act as Hyper, Meta or Super"), [
            row(LocalizedStringResource("Settings.Profiles.Keys.LeftControl", defaultValue: "Left Control (⌃) key:",
                                        comment: "Label for what the left control key acts as"),
                .leftControlKey, pressed: both([.control, .leftControl])),
            row(LocalizedStringResource("Settings.Profiles.Keys.RightControl", defaultValue: "Right Control (⌃) key:",
                                        comment: "Label for what the right control key acts as"),
                .rightControlKey, pressed: both([.control, .rightControl])),
            row(LocalizedStringResource("Settings.Profiles.Keys.LeftCommand", defaultValue: "Left Command (⌘) key:",
                                        comment: "Label for what the left command key acts as"),
                .leftCommandKey, pressed: both([.command, .leftCommand])),
            row(LocalizedStringResource("Settings.Profiles.Keys.RightCommand", defaultValue: "Right Command (⌘) key:",
                                        comment: "Label for what the right command key acts as"),
                .rightCommandKey, pressed: both([.command, .rightCommand])),
            row(LocalizedStringResource("Settings.Profiles.Keys.Function", defaultValue: "fn key:",
                                        comment: "Label for what the fn key acts as"),
                .functionKey, pressed: { _ in (NSApp as? iTermApplication)?.it_functionPressed() ?? false }),
        ]).help(help)
    }

    static let extendedModifiers: [SettingsPopupItem] = [
        .item(LocalizedStringResource("Settings.Profiles.Keys.ModifierNormal", defaultValue: "Normal",
                                      comment: "What a modifier key acts as: itself"),
              tag: 0),
        // Localization unneeded: modifier names.
        .item(verbatim: "Hyper", tag: 1),
        .item(verbatim: "Meta", tag: 2),
        .item(verbatim: "Super", tag: 3),
    ]

}

final class ProfilesKeyReportingPage: SettingsPage {
    static let identifier = "profiles.keyReporting"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.InputReporting",
                                               defaultValue: "Input Reporting",
                                               comment: "Title of Profiles › Input Reporting (how keys and the mouse are reported to programs) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [keyReporting, keyBehavior, ProfilesTerminalPage.mouseReporting]
    }

    // MARK: - Key reporting

    private var keyReporting: SettingsNode {
        .section(LocalizedStringResource("Settings.Profiles.Keys.KeyReporting",
                                         defaultValue: "Key Reporting",
                                         comment: "Header of settings about how keys are reported to apps"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Keys.CSIu",
                                              defaultValue: "Report keys using CSI u",
                                              comment: "Checkbox: keys are reported to apps with the CSI u protocol. CSI u is a protocol's name."),
                      .useLibtickitProtocol)
                .help(LocalizedStringResource("Settings.Profiles.Keys.CSIuHelp",
                                              defaultValue: "CSI u is a way of reporting keys to apps that tells apart combinations other modes can’t, such as ⌃I and Tab.",
                                              comment: "Help for the CSI u checkbox. CSI u is a protocol's name; ⌃I is control-I."),
                      learnMore: URL(string: "https://iterm2.com/documentation-csiu.html"))
                .onChange { context in
                    guard (context.value(of: SettingReference(ProfileKey<Bool>.useLibtickitProtocol)) as? Bool) == true else {
                        return
                    }
                    ProfileKeyMappingSettings.offerToRemoveIncompatibleBindings(in: context)
                },
            .checkbox(LocalizedStringResource("Settings.Profiles.Keys.AllowModifyOtherKeys",
                                              defaultValue: "Apps can change how keys are reported",
                                              comment: "Checkbox: apps may change the key reporting mode (modifyOtherKeys)"),
                      .allowModifyOtherKeys)
                .toolTip(LocalizedStringResource("Settings.Profiles.Keys.AllowModifyOtherKeysToolTip",
                                                 defaultValue: "This setting affects the older xterm control sequence (CSI > Pp m), not the Kitty control sequence related to CSI > flags u.",
                                                 comment: "Tooltip of the checkbox letting apps change how keys are reported. CSI > Pp m and CSI > flags u are control sequences; Kitty is the name of a terminal.")),
            .checkbox(LocalizedStringResource("Settings.Profiles.Keys.ApplicationKeypad",
                                              defaultValue: "Allow application keypad mode",
                                              comment: "Checkbox: apps may make the numeric keypad send application codes"),
                      .applicationKeypadAllowed)
                .toolTip(LocalizedStringResource("Settings.Profiles.Keys.ApplicationKeypadToolTip",
                                                 defaultValue: "Some programs (such as vim and emacs) want to put the numeric keypad in “application” mode. Turn this off if you always want it to act as a numeric keypad.",
                                                 comment: "Tooltip of the checkbox letting apps put the numeric keypad in application mode")),
        ])
    }

    // MARK: - Key behavior

    private var keyBehavior: SettingsNode {
        let keyMappings = SettingReference(scope: .profile, name: KEY_KEYBOARD_MAP)
        return .section(LocalizedStringResource("Settings.Profiles.Keys.KeyBehavior",
                                                defaultValue: "Key Behavior",
                                                comment: "Header of settings about what some keys do"), [
            // Stored as a key binding for the delete key.
            .checkbox(LocalizedStringResource("Settings.Profiles.Keys.DeleteSendsCtrlH",
                                              defaultValue: "Delete key sends ^H",
                                              comment: "Checkbox: the delete key sends control-H. ^H is how control-H is written; leave it as is."),
                      synthetic: "keys.deleteSendsCtrlH",
                      get: { context in
                          ProfileKeyMappingSettings.deleteSendsControlH(context.value(of: keyMappings) as? [AnyHashable: Any])
                      },
                      set: { context, on in
                          ProfileKeyMappingSettings.setDeleteSendsControlH(on, in: context)
                      })
                .edits([keyMappings]),
            .checkbox(LocalizedStringResource("Settings.Profiles.Keys.MovementKeysScroll",
                                              defaultValue: "Page up, page down, home, and end scroll outside interactive apps",
                                              comment: "Checkbox: those keys scroll the session unless a full-screen app is running"),
                      .movementKeysScrollOutsideInteractiveApps),
            .button(LocalizedStringResource("Settings.Profiles.Keys.RepairBindings",
                                            defaultValue: "Repair Broken Bindings…",
                                            comment: "Button that fixes key bindings an old bug damaged"),
                    id: "keys.repairBindings") { context in
                ProfileKeyMappingSettings.repair(in: context)
            }
            .edits([keyMappings])
            .visible(when: .custom(name: "key bindings need repair", reads: [keyMappings]) { context in
                ProfileKeyMappingSettings.needsRepair(context)
            }),
        ])
    }
}

final class ProfilesHotkeyPage: SettingsPage {
    static let identifier = "profiles.hotkey"
    static let title = LocalizedStringResource("Settings.Navigation.Profiles.Hotkey",
                                               defaultValue: "Hotkey",
                                               comment: "Title of Profiles › Hotkey (a keyboard shortcut that shows a window with the profile) in the Settings sidebar")
    static let scope = SettingReference.Scope.profile

    init() {}

    func define() -> [SettingsNode] {
        [hotkeyWindow]
    }

    // MARK: - Hotkey window

    private var hotkeyWindow: SettingsNode {
        let hotkeyUsedElsewhere = SettingsCondition.custom(name: "another profile uses the hotkey",
                                                           reads: Set(ProfileHotkeySettings.edited)) { context in
            ProfileHotkeySettings.primaryShortcutIsUsedByAnotherProfile(in: context)
        }
        let doubleTapUsedElsewhere = SettingsCondition.custom(name: "another profile uses the double-tap",
                                                              reads: Set(ProfileHotkeySettings.edited)) { context in
            ProfileHotkeySettings.modifierActivationIsUsedByAnotherProfile(in: context)
        }
        return .section(LocalizedStringResource("Settings.Profiles.Keys.HotkeyWindow",
                                                defaultValue: "Hotkey Window",
                                                comment: "Header of settings about a window a hotkey opens"), [
            .checkbox(LocalizedStringResource("Settings.Profiles.Keys.HasHotkey",
                                              defaultValue: "A hotkey opens a dedicated window with this profile",
                                              comment: "Checkbox: a keyboard shortcut shows and hides a window with this profile"),
                      .hasHotkey)
                .refinedBy([
                    .row(LocalizedStringResource("Settings.Profiles.Hotkey.Shortcut",
                                                 defaultValue: "Hotkey:",
                                                 comment: "Label of the field that records the keyboard shortcut that shows and hides this profile's window"),
                         .custom(id: "hotkey.shortcut", edits: ProfileHotkeySettings.edited) { _ in
                             ProfileHotkeySettings.makeRecorder()
                         }
                         // Profiles copied to mustn't all get the same hotkey.
                         .excludedFromBulkCopy()),
                    .label(LocalizedStringResource("Settings.Profiles.Hotkey.ShortcutInUse",
                                                   defaultValue: "⚠️ Another profile uses this shortcut",
                                                   comment: "Warning under the hotkey field when another profile's hotkey window has the same shortcut"))
                        .visible(when: hotkeyUsedElsewhere)
                        .attachedToPreviousRow(),
                    .checkbox(LocalizedStringResource("Settings.Profiles.Hotkey.DoubleTap",
                                                      defaultValue: "Double-tap key:",
                                                      comment: "Checkbox, followed by a menu of modifier keys: double-tapping that key shows and hides this profile's window"),
                              .hotKeyActivatedByModifier)
                        // Not offered to Toggle Setting, which changes settings through the
                        // classic window (whose hotkey sheet has these, out of its reach), or to
                        // Set Profile Setting: a session's own profile has no hotkey window.
                        .hiddenFromActions()
                        .inlineRefinement(
                            .popup(.hotKeyModifierActivation, [
                                // Localization unneeded: the keys' symbols and names, as on the keyboard.
                                .item(verbatim: "^ Control", tag: Int(iTermHotKeyModifierActivation.control.rawValue)),
                                .item(verbatim: "⇧ Shift", tag: Int(iTermHotKeyModifierActivation.shift.rawValue)),
                                .item(verbatim: "⌥ Option", tag: Int(iTermHotKeyModifierActivation.option.rawValue)),
                                .item(verbatim: "⌘ Command", tag: Int(iTermHotKeyModifierActivation.command.rawValue)),
                            ])),
                    .label(LocalizedStringResource("Settings.Profiles.Hotkey.DoubleTapInUse",
                                                   defaultValue: "⚠️ Another profile uses this double-tap",
                                                   comment: "Warning under the double-tap setting when another profile's hotkey window uses the same key"))
                        .visible(when: doubleTapUsedElsewhere)
                        .attachedToPreviousRow(),
                    .checkbox(LocalizedStringResource("Settings.Profiles.Hotkey.Pin",
                                                      defaultValue: "Pin hotkey window (stays open on loss of keyboard focus)",
                                                      comment: "Checkbox: the hotkey window stays open when another app or window becomes active"),
                              .hotKeyWindowAutoHides, inverted: true)
                        // Not offered to actions (see Double-tap key).
                        .hiddenFromActions()
                        .refinedBy(enabledWhen: .setting(.hotKeyWindowAutoHides, .isOn), [
                            .checkbox(LocalizedStringResource("Settings.Profiles.Hotkey.Reopen",
                                                              defaultValue: "Automatically reopen on app reactivation",
                                                              comment: "Checkbox: a hotkey window that hid when another app became active shows again when iTerm2 becomes active"),
                                      .hotKeyWindowReopensOnActivation)
                                // Not offered to actions (see Double-tap key).
                                .hiddenFromActions()
                                .toolTip(LocalizedStringResource("Settings.Profiles.Hotkey.ReopenToolTip",
                                                                 defaultValue: "Note: the window is reopened only if it was closed because another app became active.",
                                                                 comment: "Tooltip of the checkbox that reopens the hotkey window when iTerm2 becomes active")),
                        ]),
                    .checkbox(LocalizedStringResource("Settings.Profiles.Hotkey.Animate",
                                                      defaultValue: "Animate showing and hiding",
                                                      comment: "Checkbox: the hotkey window slides or fades in and out"),
                              .hotKeyWindowAnimates)
                        // Not offered to actions (see Double-tap key).
                        .hiddenFromActions(),
                    .checkbox(LocalizedStringResource("Settings.Profiles.Hotkey.Floats",
                                                      defaultValue: "Floating window",
                                                      comment: "Checkbox: the hotkey window stays above other windows"),
                              .hotKeyWindowFloats)
                        // Not offered to actions (see Double-tap key).
                        .hiddenFromActions()
                        .toolTip(LocalizedStringResource("Settings.Profiles.Hotkey.FloatsToolTip",
                                                         defaultValue: "Floating windows overlap other windows and the dock, and other apps’ Full Screen windows (if the Hotkey Window’s Space is set to All Spaces).",
                                                         comment: "Tooltip of the floating hotkey window checkbox")),
                    // On a line of its own, with the choices under it: beside them, it wraps.
                    .label(LocalizedStringResource("Settings.Profiles.Hotkey.DockClick",
                                                   defaultValue: "On Dock icon click:",
                                                   comment: "Label of the choice of what clicking iTerm2's Dock icon does to this profile's hotkey window"))
                        .prominent(),
                    .popup(.hotKeyWindowDockClickAction, [
                        .item(LocalizedStringResource("Settings.Profiles.Hotkey.DockNothing",
                                                      defaultValue: "Don’t do anything special",
                                                      comment: "Dock icon click: nothing happens to the hotkey window"),
                              tag: Int(iTermHotKeyDockPreference.doNotShow.rawValue)),
                        .item(LocalizedStringResource("Settings.Profiles.Hotkey.DockShow",
                                                      defaultValue: "Show this Hotkey Window",
                                                      comment: "Dock icon click: the hotkey window shows"),
                              tag: Int(iTermHotKeyDockPreference.alwaysShow.rawValue)),
                        .item(LocalizedStringResource("Settings.Profiles.Hotkey.DockShowIfNone",
                                                      defaultValue: "Show this Hotkey Window if no other window is open",
                                                      comment: "Dock icon click: the hotkey window shows when iTerm2 has no other window open"),
                              tag: Int(iTermHotKeyDockPreference.showIfNoOtherWindowsOpen.rawValue)),
                    ], style: .radioButtons)
                        .displayName(LocalizedStringResource("Settings.Profiles.Hotkey.DockClickName",
                                                             defaultValue: "What clicking the Dock icon does to the hotkey window",
                                                             comment: "Name of the Dock icon click setting in Settings search results"))
                        .indented()
                        .attachedToPreviousRow(),
                    // Left-aligned, as checkboxes are.
                    .buttons([
                        .button(LocalizedStringResource("Settings.Profiles.Hotkey.Additional",
                                                        defaultValue: "Additional Hotkeys…",
                                                        comment: "Button that opens a list of more keyboard shortcuts that show and hide this profile's window"),
                                id: "hotkey.additional") { context in
                            ProfileHotkeySettings.editAdditionalHotkeys(in: context)
                        }
                        .edits([SettingReference(ProfileKey<[Any]>.hotKeyAlternateShortcuts)])
                        .excludedFromBulkCopy()
                        .enabled(when: .custom(name: "has a hotkey", reads: Set(ProfileHotkeySettings.edited)) { context in
                            ProfileHotkeySettings.hasPrimaryShortcut(in: context)
                        }),
                    ]),
                ]),
            .label(LocalizedStringResource("Settings.Profiles.Hotkey.Explanation",
                                           defaultValue: "When you press the hotkey bound to this profile, a dedicated window shows or hides. Each profile with a hotkey controls its own Hotkey Window.",
                                           comment: "Note explaining hotkey windows"))
                .attachedToPreviousRow(),
        ])
    }
}
