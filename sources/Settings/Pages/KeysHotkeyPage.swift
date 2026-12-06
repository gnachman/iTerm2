//
//  KeysHotkeyPage.swift
//  iTerm2SharedARC
//
//  The new Settings window's Keys › Hotkey page: a hotkey that shows and hides all windows, one
//  for Open Quickly, and making a profile for a dedicated hotkey window.
//

import AppKit

final class KeysHotkeyPage: SettingsPage {
    static let identifier = "keys.hotkey"
    static let title = LocalizedStringResource("Settings.Navigation.Keys.Hotkey",
                                               defaultValue: "Hotkey",
                                               comment: "Title of Keys › Hotkey in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    private static let character = SettingReference(GlobalKey<Int>.hotkeyChar)
    private static let code = SettingReference(GlobalKey<Int>.hotkeyCode)
    private static let modifiers = SettingReference(GlobalKey<Int>.hotkeyModifiers)
    private static let enabled = SettingReference(GlobalKey<Bool>.hotkey)
    private static let openQuicklyCharacter = SettingReference(GlobalKey<Int>.openQuicklyHotkeyChar)
    private static let openQuicklyCode = SettingReference(GlobalKey<Int>.openQuicklyHotkeyCode)
    private static let openQuicklyModifiers = SettingReference(GlobalKey<Int>.openQuicklyHotkeyModifiers)

    /// A profile's hotkey window uses the same shortcut as the hotkey for all windows.
    static let shortcutIsOverloaded: SettingsStateID = {
        let id = SettingsStateID("keys.hotkey.shortcutIsOverloaded")
        SettingsStateRegistry.shared.register(SettingsStateSource(id: id, read: {
            let code = iTermPreferences.integer(forKey: kPreferenceKeyHotKeyCode)
            let character = iTermPreferences.integer(forKey: kPreferenceKeyHotkeyCharacter)
            guard code != 0 || character != 0 else {
                return false
            }
            // Bit patterns, so values written by hand can't trap.
            let modifiers = NSEvent.ModifierFlags(rawValue: UInt(bitPattern: iTermPreferences.integer(forKey: kPreferenceKeyHotkeyModifiers)))
            let descriptor = NSDictionary.descriptor(withKeyCode: UInt(bitPattern: code), modifiers: modifiers)
            guard let descriptor,
                  let descriptors = iTermHotKeyController.sharedInstance()?.descriptors(forProfileHotKeysExcept: nil) else {
                return false
            }
            // Descriptors are dictionaries, compared by value as the classic window compares them.
            return (descriptors as NSArray).contains(descriptor)
        }, changes: [NSNotification.Name(kReloadAllProfiles), .reloadAddressBook]))
        return id
    }()

    init() {}

    /// A shortcut's text, from the settings that store it.
    private static func shortcutString(character: SettingReference, code: SettingReference,
                                       modifiers: SettingReference, context: SettingsNodeContext) -> String {
        func int(_ setting: SettingReference) -> Int {
            SettingsValueConversion.convert(context.value(of: setting), to: Int.self) ?? 0
        }
        let theCharacter = int(character)
        let theCode = int(code)
        guard theCode != 0 || theCharacter != 0 else {
            return ""
        }
        // Truncated, so values written by hand can't trap.
        let keystroke = iTermKeystroke(virtualKeyCode: Int32(truncatingIfNeeded: theCode),
                                       hasKeyCode: true,
                                       modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(bitPattern: int(modifiers))),
                                       character: UInt32(truncatingIfNeeded: theCharacter),
                                       modifiedCharacter: UInt32(truncatingIfNeeded: theCharacter))
        return iTermKeystrokeFormatter.string(for: keystroke)
    }

    /// The parts of a keystroke the settings store: nothing for none (a cleared field).
    private static func parts(of event: NSEvent?) -> (character: Int, code: Int, modifiers: Int) {
        guard let event else {
            return (0, 0, 0)
        }
        let character = event.charactersIgnoringModifiers?.utf16.first.map(Int.init) ?? 0
        return (character, Int(event.keyCode), Int(event.it_modifierFlags.rawValue))
    }

    private static func setHotkey(character: Int, code: Int, modifiers: Int, context: SettingsNodeContext) {
        DLog("Set the hotkey to char \(character) code \(code) modifiers \(modifiers)")
        context.set(character, for: Self.character)
        context.set(code, for: Self.code)
        context.set(modifiers, for: Self.modifiers)
        iTermAppHotKeyProvider.sharedInstance().invalidate()
    }

    /// Turned on, the hotkey gets one (⌥Space) if it has none; turned off, it's unregistered.
    private static func hotkeyEnabledDidChange(_ context: SettingsNodeContext) {
        guard context.value(of: enabled) as? Bool == true else {
            iTermAppHotKeyProvider.sharedInstance().invalidate()
            return
        }
        let character = SettingsValueConversion.convert(context.value(of: Self.character), to: Int.self) ?? 0
        if character == 0 {
            setHotkey(character: Int(UnicodeScalar(" ").value),
                      code: kVK_Space,
                      modifiers: Int(NSEvent.ModifierFlags.option.rawValue),
                      context: context)
        } else {
            iTermAppHotKeyProvider.sharedInstance().invalidate()
        }
    }

    func define() -> [SettingsNode] {
        [
            .section(LocalizedStringResource("Settings.Keys.Hotkey.HotkeyWindow",
                                             defaultValue: "Hotkey Window",
                                             comment: "Header of the button that makes a profile for a dedicated hotkey window"), [
                .buttons([
                    .button(LocalizedStringResource("Settings.Keys.Hotkey.CreateDedicated",
                                                    defaultValue: "Create a Dedicated Hotkey Window…",
                                                    comment: "Button that makes a profile for a window that a hotkey shows and hides"),
                            id: "keys.hotkey.createDedicated") { context in
                        DedicatedHotkeyWindow.create(window: context.window) { profile in
                            SettingsRouter.configureHotkey(forProfileGuid: profile[KEY_GUID] as? String)
                        }
                    },
                ]),
            ]),
            .section(LocalizedStringResource("Settings.Keys.Hotkey.AllWindows",
                                             defaultValue: "All Windows Hotkey",
                                             comment: "Header of the hotkey that shows and hides all windows"), [
                .checkbox(LocalizedStringResource("Settings.Keys.Hotkey.ShowHideAll",
                                                  defaultValue: "Show/hide all windows with a system-wide hotkey",
                                                  comment: "Checkbox: a hotkey shows and hides all of iTerm2's windows, even from another app"),
                          .hotkey)
                    .onChange(Self.hotkeyEnabledDidChange)
                    .refinedBy([
                        .row(LocalizedStringResource("Settings.Keys.Hotkey.Hotkey",
                                                     defaultValue: "Hotkey:",
                                                     comment: "Label of the field that records the hotkey that shows and hides all windows"),
                             SettingsNode.custom(id: "keys.hotkey.shortcut",
                                     edits: [Self.character, Self.code, Self.modifiers]) { _ in
                                 HotkeyRecorderField(purpose: .hotkey,
                                                     isAppHotkey: true,
                                                     accessibilityName: String(localized: "Settings.Keys.Hotkey.HotkeyName",
                                                                               defaultValue: "Hotkey to show and hide all windows",
                                                                               comment: "VoiceOver name of the field that records the hotkey that shows and hides all windows"),
                                                     read: { context in
                                                         Self.shortcutString(character: Self.character, code: Self.code,
                                                                             modifiers: Self.modifiers, context: context)
                                                     },
                                                     record: { event, context in
                                                         let parts = Self.parts(of: event)
                                                         Self.setHotkey(character: parts.character, code: parts.code,
                                                                        modifiers: parts.modifiers, context: context)
                                                         if event == nil {
                                                             // No hotkey: none to show and hide.
                                                             context.set(false, for: Self.enabled)
                                                             Self.hotkeyEnabledDidChange(context)
                                                         }
                                                     })
                             }),
                        .label(LocalizedStringResource("Settings.Keys.Hotkey.Overloaded",
                                                       defaultValue: "⚠️ A profile also uses this shortcut",
                                                       comment: "Warning that a profile's hotkey window has the same shortcut as the hotkey for all windows"))
                            .visible(when: .state(Self.shortcutIsOverloaded))
                            .attachedToPreviousRow(),
                    ]),
            ]),
            .section(LocalizedStringResource("Settings.Keys.Hotkey.OpenQuickly",
                                             defaultValue: "Open Quickly",
                                             comment: "Header of the Open Quickly hotkey setting"), [
                .row(LocalizedStringResource("Settings.Keys.Hotkey.OpenQuicklyHotkey",
                                             defaultValue: "Hotkey:",
                                             comment: "Label of the field that records the hotkey that opens Open Quickly"),
                     SettingsNode.custom(id: "keys.hotkey.openQuickly",
                             edits: [Self.openQuicklyCharacter, Self.openQuicklyCode, Self.openQuicklyModifiers]) { _ in
                         HotkeyRecorderField(purpose: .openQuicklyHotkey,
                                             isAppHotkey: false,
                                             accessibilityName: String(localized: "Settings.Keys.Hotkey.OpenQuicklyName",
                                                                       defaultValue: "Open Quickly hotkey",
                                                                       comment: "VoiceOver name of the field that records the Open Quickly hotkey"),
                                             read: { context in
                                                 Self.shortcutString(character: Self.openQuicklyCharacter, code: Self.openQuicklyCode,
                                                                     modifiers: Self.openQuicklyModifiers, context: context)
                                             },
                                             record: { event, context in
                                                 // None (a cleared field) unregisters it.
                                                 let parts = Self.parts(of: event)
                                                 context.set(parts.character, for: Self.openQuicklyCharacter)
                                                 context.set(parts.code, for: Self.openQuicklyCode)
                                                 context.set(parts.modifiers, for: Self.openQuicklyModifiers)
                                                 OpenQuicklyHotKeyProvider.shared.invalidate()
                                             })
                     }),
                .label(LocalizedStringResource("Settings.Keys.Hotkey.OpenQuicklyNote",
                                               defaultValue: "When set, the Open Quickly window can be opened even when another app is active.",
                                               comment: "Explains the Open Quickly hotkey")),
            ]),
        ]
    }
}

/// A field that records a hotkey.
final class HotkeyRecorderField: NSView, SettingsFormCustomView, iTermShortcutInputViewDelegate {
    let input = iTermShortcutInputView(frame: NSRect(x: 0, y: 0, width: 215, height: 22))
    /// Records the hotkey for all windows (SettingsRouter.isRecordingAppHotkey).
    let isAppHotkey: Bool
    private let read: (SettingsNodeContext) -> String
    private let record: (NSEvent?, SettingsNodeContext) -> Void
    private weak var context: SettingsNodeContext?

    init(purpose: iTermShortcutInputViewPurpose,
         isAppHotkey: Bool,
         accessibilityName: String,
         read: @escaping (SettingsNodeContext) -> String,
         record: @escaping (NSEvent?, SettingsNodeContext) -> Void) {
        self.isAppHotkey = isAppHotkey
        self.read = read
        self.record = record
        super.init(frame: .zero)
        input.leaderAllowed = false
        input.purpose = purpose
        input.shortcutDelegate = self
        input.translatesAutoresizingMaskIntoConstraints = false
        input.setAccessibilityLabel(accessibilityName)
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
        self.context = context
        input.isEnabled = enabled
        // Not while one is being recorded.
        guard window?.firstResponder !== input else {
            return
        }
        input.stringValue = read(context)
    }

    func shortcutInputView(_ view: iTermShortcutInputView, didReceiveKeyPress event: NSEvent?) {
        guard let context else {
            return
        }
        record(event, context)
        // Recording's done.
        window?.makeFirstResponder(nil)
        input.stringValue = read(context)
    }
}

/// Makes a profile for a dedicated hotkey window, asking for its hotkey in a sheet. Shared by the
/// classic and new Settings windows.
@objc(iTermDedicatedHotkeyWindow)
final class DedicatedHotkeyWindow: NSObject {
    // Not localized: a generated profile's name is matched by this exact string, and localizing
    // it would make duplicate profiles per language.
    private static let generatedProfileName = "Hotkey Window"

    /// `configureExisting` is called with the profile to configure when there's already one with
    /// a hotkey window and the user chooses to configure it instead.
    @objc(createInWindow:configureExisting:)
    static func create(window: NSWindow?, configureExisting: @escaping ([AnyHashable: Any]) -> Void) {
        let controller = iTermHotKeyController.sharedInstance()
        let profileHotKeys = controller?.profileHotKeys ?? []
        if !profileHotKeys.isEmpty {
            let names = profileHotKeys.map { "“\($0.profile[KEY_NAME] as? String ?? "")”" } as NSArray
            let joinedNames = names.componentsJoinedWithOxfordComma() ?? ""
            // OK goes on to a sheet on the Settings window where a hotkey must be typed.
            let ok = iTermWarningAction.localOnlyAction(withLabel: iTermLocalizedOK())
            var actions: [Any] = [ok, iTermLocalizedCancel()]
            var cancel = iTermWarningSelection.kiTermWarningSelection1
            var edit = iTermWarningSelection.kItermWarningSelectionError
            var namesSentence: String
            if profileHotKeys.count == 1 {
                namesSentence = String(format: String(localized: "KeysPreferences.ExistingHotkeyProfileSingular",
                                                      defaultValue: "You already have a Profile with a Hotkey Window named %@",
                                                      comment: "Warning when one existing profile already has a hotkey window; %@ is the profile name"),
                                       joinedNames)
                // Configure Existing Profile opens Settings to that profile's hotkey editor.
                actions = [ok,
                           iTermWarningAction.localOnlyAction(withLabel: String(localized: "KeysPreferences.ConfigureExistingProfile",
                                                                                defaultValue: "Configure Existing Profile",
                                                                                comment: "Button to configure an existing hotkey window profile")),
                           iTermLocalizedCancel()]
                edit = .kiTermWarningSelection1
                cancel = .kiTermWarningSelection2
            } else {
                namesSentence = String(format: String(localized: "KeysPreferences.ExistingHotkeyProfilePlural",
                                                      defaultValue: "You already have Profiles with Hotkey Windows named %@",
                                                      comment: "Warning when multiple existing profiles already have hotkey windows; %@ is the profile names"),
                                       joinedNames)
            }
            namesSentence = (namesSentence as NSString).insertingTerminalPunctuation(".")
            let selection = iTermWarning.show(withTitle: namesSentence,
                                              actions: actions,
                                              accessory: nil,
                                              identifier: "NoSyncSuppressAddAnotherHotkeyProfileWarning",
                                              silenceable: .kiTermWarningTypePersistent,
                                              heading: String(localized: "KeysPreferences.AddAnotherHotkeyProfileHeading",
                                                              defaultValue: "Add Another Hotkey Window Profile?",
                                                              comment: "Heading asking whether to add another hotkey window profile"),
                                              window: window)
            // Dismissed some other way (its window closed): do nothing.
            if selection == cancel || selection == .kItermWarningSelectionError {
                return
            }
            if selection == edit, let profile = profileHotKeys.first?.profile {
                configureExisting(profile)
                return
            }
        }
        guard let window else {
            return
        }
        let model = iTermHotkeyPreferencesModel()
        let panel = iTermHotkeyPreferencesWindowController()
        panel.setExplanation(String(localized: "KeysPreferences.HotkeyPanelExplanation",
                                    defaultValue: "This panel helps you configure a new profile that will be bound to a keystroke you assign. Pressing the hotkey (even when iTerm2 is not active) will toggle a special window.",
                                    comment: "Explanation shown in the hotkey window configuration panel"))
        panel.descriptorsInUseByOtherProfiles = controller?.descriptors(forProfileHotKeysExcept: nil) ?? []
        panel.model = model
        guard let sheet = panel.window else {
            return
        }
        window.beginSheet(sheet) { response in
            // The sheet's completion keeps the panel's controller until it's done.
            withExtendedLifetime(panel) {}
            guard response == .OK, model.hotKeyAssigned else {
                return
            }
            let name = addProfile(model: model)
            // Once the sheet has gone.
            DispatchQueue.main.async {
                showConfigured(name: name)
            }
        }
    }

    private static func showConfigured(name: String) {
        iTermWarning.show(withTitle: String(format: String(localized: "KeysPreferences.HotkeyConfiguredBody",
                                                           defaultValue: "A new profile called “%@” was created for you. It is tuned to work well for the Hotkey Window feature and it can be customized in the Profiles tab.",
                                                           comment: "Body explaining the newly created hotkey window profile; the placeholder is the profile name"),
                                            name),
                          actions: [iTermLocalizedOK()],
                          accessory: nil,
                          identifier: nil,
                          silenceable: .kiTermWarningTypePersistent,
                          heading: String(localized: "KeysPreferences.HotkeyConfiguredTitle",
                                          defaultValue: "Hotkey Window Successfully Configured",
                                          comment: "Title shown after successfully configuring a hotkey window profile"),
                          window: nil)
    }

    /// Adds a profile tuned for a hotkey window, from the default profile and `model`. Returns its
    /// name.
    private static func addProfile(model: iTermHotkeyPreferencesModel) -> String {
        let profiles = ProfileModel.sharedInstance()!
        var dict = (profiles.defaultBookmark() as? [String: Any]) ?? [:]
        dict[KEY_WINDOW_TYPE] = Int(iTermWindowType.WINDOW_TYPE_TOP_PERCENTAGE.rawValue)
        dict[KEY_WIDTH_PERCENTAGE] = 100
        dict[KEY_HEIGHT_PERCENTAGE] = -1
        dict[KEY_ROWS] = 25
        dict[KEY_TRANSPARENCY] = 0.3
        dict[KEY_INITIAL_USE_TRANSPARENCY] = true
        dict[KEY_BLEND] = 0.5
        dict[KEY_BLUR_RADIUS] = 2.0
        dict[KEY_BLUR] = true
        dict[KEY_SCREEN] = -1
        dict[KEY_SPACE] = iTermProfileSpaceSetting.joinsAllSpaces.rawValue
        dict[KEY_SHORTCUT] = ""
        var name = generatedProfileName
        var number = 1
        while profiles.bookmark(withName: name) != nil {
            name = "\(generatedProfileName) (\(number))"
            number += 1
        }
        dict[KEY_NAME] = name
        dict[KEY_DEFAULT_BOOKMARK] = "No"
        let guid = ProfileModel.freshGuid()!
        dict[KEY_GUID] = guid
        // ⌘T opens a new tab with this profile.
        var keyboardMap = (dict[KEY_KEYBOARD_MAP] as? [String: Any]) ?? [:]
        let action = iTermKeyBindingAction.withAction(.ACTION_NEW_TAB_WITH_PROFILE,
                                                      parameter: guid,
                                                      escaping: .common,
                                                      applyMode: .currentSession)
        let keystroke = iTermKeystroke.withCharacter(UInt16(UnicodeScalar("t").value), modifierFlags: .command)
        keyboardMap[keystroke.serialized] = action?.dictionaryValue
        dict[KEY_KEYBOARD_MAP] = keyboardMap
        dict.removeValue(forKey: KEY_TAGS)
        // The hotkey settings chosen in the sheet.
        for (key, value) in model.dictionaryValue {
            dict[key] = value
        }
        profiles.addBookmark(dict)
        profiles.flush()
        NotificationCenter.default.post(name: NSNotification.Name(kReloadAllProfiles), object: nil)
        return name
    }
}
