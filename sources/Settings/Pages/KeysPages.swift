//
//  KeysPages.swift
//  iTerm2
//
//  Settings › Keys › Navigation Shortcuts, Remap Modifiers and System, in the new Settings window.
//  (Keys › Key Bindings is KeysKeyBindingsPage.)
//

import AppKit
import Carbon

final class KeysNavigationShortcutsPage: SettingsPage {
    static let identifier = "keys.navigationShortcuts"
    static let title = LocalizedStringResource("Settings.Navigation.Keys.NavigationShortcuts",
                                               defaultValue: "Navigation Shortcuts",
                                               comment: "Title of Keys › Navigation Shortcuts in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    private static let none = 9
    private static let shortcuts: [GlobalKey<Int>] = [.switchWindowModifier, .switchTabModifier, .switchPaneModifier]

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .row(LocalizedStringResource("Settings.Keys.NavigationShortcuts.Window",
                                             defaultValue: "Shortcut to activate a window:",
                                             comment: "Label of the modifier that, with a number, activates a window"),
                     Self.popup(.switchWindowModifier)),
                .row(LocalizedStringResource("Settings.Keys.NavigationShortcuts.Tab",
                                             defaultValue: "Shortcut to select a tab:",
                                             comment: "Label of the modifier that, with a number, selects a tab"),
                     Self.popup(.switchTabModifier)),
                .row(LocalizedStringResource("Settings.Keys.NavigationShortcuts.Pane",
                                             defaultValue: "Shortcut to choose a split pane:",
                                             comment: "Label of the modifier that, with a number, chooses a split pane"),
                     Self.popup(.switchPaneModifier)),
                .checkbox(LocalizedStringResource("Settings.Keys.NavigationShortcuts.EmulateUS",
                                                  defaultValue: "Emulate U.S. keyboard",
                                                  comment: "Checkbox: number shortcuts use the keys where a U.S. keyboard has its numbers"),
                          .useVirtualKeyCodesForDetectingDigits)
                    .help(LocalizedStringResource("Settings.Keys.NavigationShortcuts.EmulateUSHelp",
                                                  defaultValue: "Some keyboard layouts (such as AZERTY) require a modifier to press a number key. This causes problems for switching to a window, tab, or split pane by pressing modifier+number: you might need other modifiers or conflicting modifiers. When “Emulate US Keyboard” is enabled, you can press the configured modifier plus the key on the top row that corresponds to a number key on a US keyboard. For example, on AZERTY, the & key would act as the 1 key.",
                                                  comment: "Help explaining the Emulate US Keyboard option")),
            ]),
        ]
    }

    /// A shortcut's modifier. A modifier is used by one shortcut at most: choosing one another
    /// shortcut uses takes it away from that one.
    private static func popup(_ key: GlobalKey<Int>) -> SettingsNode {
        let number = String(localized: "Settings.Keys.NavigationShortcuts.Number", defaultValue: "Number",
                            comment: "Part of a navigation shortcut: a number key, after a modifier symbol such as ⌘")
        let items: [SettingsPopupItem] = [
            .item(LocalizedStringResource("Settings.Keys.NavigationShortcuts.None", defaultValue: "No Shortcut", comment: "Navigation shortcut: none"), tag: none),
            .item(verbatim: "⌥ \(number)", tag: 5),
            .item(verbatim: "⌘ \(number)", tag: 4),
            .item(verbatim: "⌥⌘ \(number)", tag: 6),
            .item(verbatim: "^ \(number)", tag: 1),
        ]
        return SettingsNode.popup(key, items)
        .onChange { context in
            let changed = SettingReference(key)
            let value = context.value(of: changed) as? Int ?? none
            if value != none {
                for other in shortcuts where other.name != key.name {
                    let reference = SettingReference(other)
                    if context.value(of: reference) as? Int == value {
                        context.set(none, for: reference)
                    }
                }
            }
            let tabModifier = iTermPreferences.int(forKey: kPreferenceKeySwitchTabModifier)
            NotificationCenter.default.post(name: NSNotification.Name("kPSMModifierChangedNotification"),
                                            object: nil,
                                            userInfo: ["TabModifier": iTermPreferences.mask(for: iTermPreferencesModifierTag(rawValue: tabModifier) ?? .preferenceModifierTagNone)])
        }
    }
}

final class KeysRemapModifiersPage: SettingsPage {
    static let identifier = "keys.remapModifiers"
    static let title = LocalizedStringResource("Settings.Navigation.Keys.RemapModifiers",
                                               defaultValue: "Remap Modifiers",
                                               comment: "Title of Keys › Remap Modifiers in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    /// Each remappable key and what it is when not remapped (iTermPreferencesModifierTag).
    private static let keys: [(key: GlobalKey<Int>, unremapped: Int, label: LocalizedStringResource)] = [
        (.leftControl, 11, LocalizedStringResource("Settings.Keys.Remap.LeftControl", defaultValue: "Remap left control (⌃) key to:", comment: "Label of what the left control key acts as")),
        (.rightControl, 12, LocalizedStringResource("Settings.Keys.Remap.RightControl", defaultValue: "Remap right control (⌃) key to:", comment: "Label of what the right control key acts as")),
        (.leftOption, 2, LocalizedStringResource("Settings.Keys.Remap.LeftOption", defaultValue: "Remap left option (⌥) key to:", comment: "Label of what the left option key acts as")),
        (.rightOption, 3, LocalizedStringResource("Settings.Keys.Remap.RightOption", defaultValue: "Remap right option (⌥) key to:", comment: "Label of what the right option key acts as")),
        (.leftCommand, 7, LocalizedStringResource("Settings.Keys.Remap.LeftCommand", defaultValue: "Remap left command (⌘) key to:", comment: "Label of what the left command key acts as")),
        (.rightCommand, 8, LocalizedStringResource("Settings.Keys.Remap.RightCommand", defaultValue: "Remap right command (⌘) key to:", comment: "Label of what the right command key acts as")),
        (.functionKeyRemapping, 10, LocalizedStringResource("Settings.Keys.Remap.Function", defaultValue: "Remap fn key to:", comment: "Label of what the fn key acts as")),
    ]

    init() {}

    func define() -> [SettingsNode] {
        let anyRemapped = Self.keys.map { SettingsCondition.setting($0.key, .equals($0.unremapped)) }
            .reduce(SettingsCondition.always) { $0 && $1 }
        return [
            .section(Self.keys.map { entry in
                .row(entry.label, .popup(entry.key, Self.items)
                    .onChange(Self.updateRemapping)
                    // Remapped keys stand out, as in the classic window.
                    .titleHighlighted(when: !.setting(entry.key, .equals(entry.unremapped))))
            } + [
                // Lined up with the rows' titles, where it's easy to find.
                .buttons([
                    .button(LocalizedStringResource("Settings.Keys.Remap.Reset",
                                                    defaultValue: "Reset to Defaults",
                                                    comment: "Button that puts every modifier key back to itself"),
                            id: "keys.remap.reset") { context in
                        for entry in Self.keys {
                            context.set(entry.unremapped, for: SettingReference(entry.key))
                        }
                        Self.updateRemapping(context)
                    }
                    .enabled(when: !anyRemapped),
                ]),
            ]),
            .section([
                .checkbox(LocalizedStringResource("Settings.Keys.Remap.Globally",
                                                  defaultValue: "Remap modifiers globally",
                                                  comment: "Checkbox: remapped modifiers apply to other apps and system shortcuts too"),
                          .remapModifiersGlobally)
                    .help(LocalizedStringResource("Settings.Keys.Remap.GloballyHelp",
                                                  defaultValue: "When enabled, modifiers are remapped in a way that affects system shortcuts and third-party apps that receive keystrokes in the background. For example, if you remap the ⌥ to ⌘ and **Remap modifiers globally** is enabled then you could press ⌥-Tab to switch apps.",
                                                  comment: "Help (Markdown) for remapping modifiers globally")),
            ]),
        ]
    }

    private static let items: [SettingsPopupItem] = [
        .item(LocalizedStringResource("Settings.Keys.Remap.ToLeftControl", defaultValue: "⌃ Left Control", comment: "A modifier key: left control"), tag: 11),
        .item(LocalizedStringResource("Settings.Keys.Remap.ToRightControl", defaultValue: "⌃ Right Control", comment: "A modifier key: right control"), tag: 12),
        .item(LocalizedStringResource("Settings.Keys.Remap.ToLeftOption", defaultValue: "⌥ Left Option", comment: "A modifier key: left option"), tag: 2),
        .item(LocalizedStringResource("Settings.Keys.Remap.ToRightOption", defaultValue: "⌥ Right Option", comment: "A modifier key: right option"), tag: 3),
        .item(LocalizedStringResource("Settings.Keys.Remap.ToLeftCommand", defaultValue: "⌘ Left Command", comment: "A modifier key: left command"), tag: 7),
        .item(LocalizedStringResource("Settings.Keys.Remap.ToRightCommand", defaultValue: "⌘ Right Command", comment: "A modifier key: right command"), tag: 8),
        .item(LocalizedStringResource("Settings.Keys.Remap.ToFunction", defaultValue: "fn Function", comment: "A modifier key: fn"), tag: 10),
    ]

    /// What remaps the keys. Tests stand in for it, so as not to install event taps.
    static var remapper: ModifierRemapping = iTermModifierRemapper.sharedInstance()

    /// Remapping needs event taps (which may ask for Accessibility permission), and only while
    /// something is remapped: they filter every keystroke, so they go once nothing is (after
    /// Reset to Defaults, say), as in the classic window.
    private static func updateRemapping(_ context: SettingsNodeContext) {
        remapper.isRemappingModifiers = remapper.isAnyModifierRemapped
    }
}

/// What the Remap Modifiers page needs of iTermModifierRemapper.
protocol ModifierRemapping: AnyObject {
    var isAnyModifierRemapped: Bool { get }
    var isRemappingModifiers: Bool { get set }
}

extension iTermModifierRemapper: ModifierRemapping {}

final class KeysSystemPage: SettingsPage {
    static let identifier = "keys.system"
    static let title = LocalizedStringResource("Settings.Navigation.Keys.System",
                                               defaultValue: "System",
                                               comment: "Title of Keys › System in the Settings sidebar")
    static let scope = SettingReference.Scope.global

    init() {}

    func define() -> [SettingsNode] {
        [
            .section([
                .checkbox(LocalizedStringResource("Settings.Keys.System.ForceKeyboard",
                                                  defaultValue: "Force keyboard",
                                                  comment: "Checkbox: iTerm2 switches to the chosen keyboard layout while it's active"),
                          .forceKeyboard)
                    // About the checkbox, so not dimmed with the settings it turns on while it's
                    // off.
                    .refinedBy(enabledWhen: .always, [
                        .label(LocalizedStringResource("Settings.Keys.System.ForceKeyboardNote",
                                                       defaultValue: "This will force iTerm2 to use the specified keyboard locale instead of the system keyboard.",
                                                       comment: "Note under the Force keyboard checkbox"))
                            .attachedToPreviousRow(),
                    ])
                    .refinedBy([
                        .row(LocalizedStringResource("Settings.Keys.System.KeyboardLayout",
                                                     defaultValue: "Keyboard layout:",
                                                     comment: "Label of the menu of keyboard layouts iTerm2 forces"),
                             .popup(.keyboardLocale, .lazy(rebuildOn: [Self.inputSourcesChanged],
                                                           build: { _ in Self.keyboardLayouts() }))
                                 .searchKeywords([
                                     LocalizedStringResource("Settings.Search.Keys.KeyboardLocale", defaultValue: "Keyboard locale", comment: "Words that find a setting in Settings search, from what the classic Settings window said about it. Not shown."),
                                 ])),
                        .checkbox(LocalizedStringResource("Settings.Keys.System.OncePerSession",
                                                          defaultValue: "Only force once per session when it first receives keyboard focus",
                                                          comment: "Checkbox under “Force keyboard”: force the layout only the first time a session is focused"),
                                  .forceKeyboardOncePerSession)
                            .toolTip(LocalizedStringResource("Settings.Keys.System.OncePerSessionToolTip",
                                                             defaultValue: "When “Force keyboard” is on, iTerm2 continuously forces the selected layout while it is active, so you cannot switch to another layout within a session. Turn this on to force the layout only once, the first time a newly created terminal receives keyboard focus, leaving you free to change it afterward.",
                                                             comment: "Tooltip of the force-once-per-session checkbox")),
                    ]),
                .checkbox(LocalizedStringResource("Settings.Keys.System.SymbolicHotKeys",
                                                  defaultValue: "Respect shortcuts from System Settings › Keyboard › Keyboard Shortcuts › Keyboard",
                                                  comment: "Checkbox: keyboard shortcuts defined in System Settings work in iTerm2"),
                          .allowSymbolicHotKeys),
            ]),
        ]
    }

    /// The system says its keyboard layouts changed on the distributed notification center; this
    /// says so on the default one, where the layouts menu listens.
    private static let inputSourcesChanged: Notification.Name = {
        let name = Notification.Name("iTermSettingsKeyboardInputSourcesChanged")
        DistributedNotificationCenter.default().addObserver(forName: NSNotification.Name(kTISNotifyEnabledKeyboardInputSourcesChanged as String),
                                                            object: nil,
                                                            queue: .main) { _ in
            NotificationCenter.default.post(name: name, object: nil)
        }
        return name
    }()

    /// The keyboard layouts the system has, by name, storing their identifiers.
    private static func keyboardLayouts() -> [SettingsPopupItem] {
        guard let sources = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        func property(_ source: TISInputSource, _ key: CFString) -> String? {
            guard let pointer = TISGetInputSourceProperty(source, key) else {
                return nil
            }
            return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
        }
        let layouts: [(name: String, id: String)] = sources.compactMap { source in
            guard property(source, kTISPropertyInputSourceCategory) == kTISCategoryKeyboardInputSource as String,
                  let id = property(source, kTISPropertyInputSourceID),
                  let name = property(source, kTISPropertyLocalizedName) else {
                return nil
            }
            return (name, id)
        }
        return layouts.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { .item(verbatim: $0.name, value: $0.id) }
    }
}
