//
//  SettingsNavigation.swift
//  iTerm2
//
//  Where every page is in the new Settings window (docs/settings-rewrite.md, “Window and
//  navigation”). It follows the classic window's panes and tabs. Places whose page hasn't been
//  converted yet say where they are in the classic window instead, and the new window offers to
//  open it there.
//

import AppKit

enum SettingsNavigation {
    static let tree: [SettingsCategory] = [
        .category("general", LocalizedStringResource("Settings.Navigation.General", defaultValue: "General", comment: "Title of the General category in the Settings sidebar"), icon: .gearshape, [
            classic("general.startup", LocalizedStringResource("Settings.Navigation.General.Startup", defaultValue: "Startup", comment: "Title of General › Startup in the Settings sidebar"), .setting("OpenArrangementAtStartup")),
            classic("general.closing", LocalizedStringResource("Settings.Navigation.General.Closing", defaultValue: "Closing", comment: "Title of General › Closing in the Settings sidebar"), .setting("PromptOnQuit")),
            classic("general.magic", LocalizedStringResource("Settings.Navigation.General.Magic", defaultValue: "Magic", comment: "Title of General › Magic in the Settings sidebar"), .setting("EnableAPIServer")),
            .category("general.ai", LocalizedStringResource("Settings.Navigation.General.AI", defaultValue: "AI", comment: "Title of General › AI in the Settings sidebar"), [
                classic("general.ai.general", LocalizedStringResource("Settings.Navigation.General.AI.General", defaultValue: "General", comment: "Title of General › AI › General in the Settings sidebar"), .setting("AI Safety Check")),
                classic("general.ai.prompts", LocalizedStringResource("Settings.Navigation.General.AI.Prompts", defaultValue: "Prompts", comment: "Title of General › AI › Prompts in the Settings sidebar"), .setting("NoUserDefaultAIPromptPlaceholder")),
                classic("general.ai.features", LocalizedStringResource("Settings.Navigation.General.AI.Features", defaultValue: "Features", comment: "Title of General › AI › Features in the Settings sidebar"), .setting("AICompletion")),
            ]),
            classic("general.softwareUpdate", LocalizedStringResource("Settings.Navigation.General.SoftwareUpdate", defaultValue: "Software Update", comment: "Title of General › Software Update in the Settings sidebar"), .setting("CheckTestRelease")),
            classic("general.selection", LocalizedStringResource("Settings.Navigation.General.Selection", defaultValue: "Selection", comment: "Title of General › Selection in the Settings sidebar"), .setting("AllowClipboardAccess")),
            classic("general.window", LocalizedStringResource("Settings.Navigation.General.Window", defaultValue: "Window", comment: "Title of General › Window in the Settings sidebar"), .setting("AdjustWindowForFontSizeChange")),
            classic("general.settings", LocalizedStringResource("Settings.Navigation.General.Settings", defaultValue: "Settings", comment: "Title of General › Settings, about where settings are stored in the Settings sidebar"), .setting("LoadPrefsFromCustomFolder")),
            classic("general.tmux", LocalizedStringResource("Settings.Navigation.General.Tmux", defaultValue: "tmux", comment: "Title of General › tmux in the Settings sidebar"), .setting("AutoHideTmuxClientSession")),
            classic("general.experimental", LocalizedStringResource("Settings.Navigation.General.Experimental", defaultValue: "Experimental", comment: "Title of General › Experimental in the Settings sidebar"), .setting("Bidi")),
        ]),
        .category("appearance", LocalizedStringResource("Settings.Navigation.Appearance", defaultValue: "Appearance", comment: "Title of the Appearance category in the Settings sidebar"), icon: .paintbrush, [
            classic("appearance.general", LocalizedStringResource("Settings.Navigation.Appearance.General", defaultValue: "General", comment: "Title of Appearance › General in the Settings sidebar"), .setting("HideFromDockAndAppSwitcher")),
            classic("appearance.windows", LocalizedStringResource("Settings.Navigation.Appearance.Windows", defaultValue: "Windows", comment: "Title of Appearance › Windows in the Settings sidebar"), .setting("DisableFullscreenTransparency")),
            classic("appearance.tabs", LocalizedStringResource("Settings.Navigation.Appearance.Tabs", defaultValue: "Tabs", comment: "Title of Appearance › Tabs in the Settings sidebar"), .setting("AddNewTabAtEndOfTabs")),
            classic("appearance.panes", LocalizedStringResource("Settings.Navigation.Appearance.Panes", defaultValue: "Panes", comment: "Title of Appearance › Panes in the Settings sidebar"), .setting("PerPaneBackgroundImage")),
            classic("appearance.dimming", LocalizedStringResource("Settings.Navigation.Appearance.Dimming", defaultValue: "Dimming", comment: "Title of Appearance › Dimming in the Settings sidebar"), .setting("DimBackgroundWindows")),
        ]),
        .category("profiles", LocalizedStringResource("Settings.Navigation.Profiles", defaultValue: "Profiles", comment: "Title of the Profiles category in the Settings sidebar"), icon: .personCropCircle, profileScoped: true, [
            classic("profiles.general", LocalizedStringResource("Settings.Navigation.Profiles.General", defaultValue: "General", comment: "Title of Profiles › General in the Settings sidebar"), .pane(.profiles)),
            classic("profiles.colors", LocalizedStringResource("Settings.Navigation.Profiles.Colors", defaultValue: "Colors", comment: "Title of Profiles › Colors in the Settings sidebar"), .setting("Active Pane Border Color")),
            classic("profiles.text", LocalizedStringResource("Settings.Navigation.Profiles.Text", defaultValue: "Text", comment: "Title of Profiles › Text in the Settings sidebar"), .setting("ASCII Anti Aliased")),
            classic("profiles.web", LocalizedStringResource("Settings.Navigation.Profiles.Web", defaultValue: "Web", comment: "Title of Profiles › Web, for browser profiles in the Settings sidebar"), .setting("Browser Zoom")),
            classic("profiles.window", LocalizedStringResource("Settings.Navigation.Profiles.Window", defaultValue: "Window", comment: "Title of Profiles › Window in the Settings sidebar"), .setting("Background Image Folder Interval")),
            classic("profiles.terminal", LocalizedStringResource("Settings.Navigation.Profiles.Terminal", defaultValue: "Terminal", comment: "Title of Profiles › Terminal in the Settings sidebar"), .setting("Allow Alternate Mouse Scroll")),
            classic("profiles.session", LocalizedStringResource("Settings.Navigation.Profiles.Session", defaultValue: "Session", comment: "Title of Profiles › Session in the Settings sidebar"), .setting("Archive Directory")),
            .category("profiles.keys", LocalizedStringResource("Settings.Navigation.Profiles.Keys", defaultValue: "Keys", comment: "Title of Profiles › Keys in the Settings sidebar"), [
                classic("profiles.keys.general", LocalizedStringResource("Settings.Navigation.Profiles.Keys.General", defaultValue: "General", comment: "Title of Profiles › Keys › General in the Settings sidebar"), .setting("Allow modifyOtherKeys")),
                classic("profiles.keys.keyBindings", LocalizedStringResource("Settings.Navigation.Profiles.Keys.KeyBindings", defaultValue: "Key Bindings", comment: "Title of Profiles › Keys › Key Bindings in the Settings sidebar"), .pane(.profiles)),
            ]),
            classic("profiles.advanced", LocalizedStringResource("Settings.Navigation.Profiles.Advanced", defaultValue: "Advanced", comment: "Title of Profiles › Advanced in the Settings sidebar"), .setting("Enable Triggers in Interactive Apps")),
        ]),
        .category("keys", LocalizedStringResource("Settings.Navigation.Keys", defaultValue: "Keys", comment: "Title of the Keys category in the Settings sidebar"), icon: .keyboard, [
            classic("keys.keyBindings", LocalizedStringResource("Settings.Navigation.Keys.KeyBindings", defaultValue: "Key Bindings", comment: "Title of Keys › Key Bindings in the Settings sidebar"), .setting("LanguageAgnosticKeyBindings")),
            classic("keys.navigationShortcuts", LocalizedStringResource("Settings.Navigation.Keys.NavigationShortcuts", defaultValue: "Navigation Shortcuts", comment: "Title of Keys › Navigation Shortcuts in the Settings sidebar"), .setting("SwitchPaneModifier")),
            classic("keys.hotkey", LocalizedStringResource("Settings.Navigation.Keys.Hotkey", defaultValue: "Hotkey", comment: "Title of Keys › Hotkey in the Settings sidebar"), .setting("Hotkey")),
            classic("keys.remapModifiers", LocalizedStringResource("Settings.Navigation.Keys.RemapModifiers", defaultValue: "Remap Modifiers", comment: "Title of Keys › Remap Modifiers in the Settings sidebar"), .setting("FunctionKey")),
            classic("keys.system", LocalizedStringResource("Settings.Navigation.Keys.System", defaultValue: "System", comment: "Title of Keys › System in the Settings sidebar"), .setting("AllowSymbolicHotKeys")),
        ]),
        .category("pointer", LocalizedStringResource("Settings.Navigation.Pointer", defaultValue: "Pointer", comment: "Title of the Pointer category, for mouse and trackpad settings in the Settings sidebar"), icon: .cursorarrow, [
            .page(PointerGeneralPage.self),
            classic("pointer.bindings", LocalizedStringResource("Settings.Navigation.Pointer.Bindings", defaultValue: "Bindings", comment: "Title of Pointer › Bindings in the Settings sidebar"), .pane(.pointer)),
        ]),
        .category("arrangements", LocalizedStringResource("Settings.Navigation.Arrangements", defaultValue: "Arrangements", comment: "Title of the Arrangements category in the Settings sidebar"), icon: .rectangle3Group, [
            classic("arrangements.arrangements", LocalizedStringResource("Settings.Navigation.Arrangements.Arrangements", defaultValue: "Arrangements", comment: "Title of Arrangements › Arrangements in the Settings sidebar"), .pane(.arrangements)),
            classic("arrangements.workgroups", LocalizedStringResource("Settings.Navigation.Arrangements.Workgroups", defaultValue: "Workgroups", comment: "Title of Arrangements › Workgroups in the Settings sidebar"), .pane(.arrangements)),
        ]),
        .category("shortcuts", LocalizedStringResource("Settings.Navigation.Shortcuts", defaultValue: "Shortcuts", comment: "Title of the Shortcuts category, for actions and snippets in the Settings sidebar"), icon: .command, [
            classic("shortcuts.actions", LocalizedStringResource("Settings.Navigation.Shortcuts.Actions", defaultValue: "Actions", comment: "Title of Shortcuts › Actions in the Settings sidebar"), .pane(.shortcuts)),
            classic("shortcuts.snippets", LocalizedStringResource("Settings.Navigation.Shortcuts.Snippets", defaultValue: "Snippets", comment: "Title of Shortcuts › Snippets in the Settings sidebar"), .pane(.shortcuts)),
        ]),
        classic("advanced", LocalizedStringResource("Settings.Navigation.Advanced", defaultValue: "Advanced", comment: "Title of the Advanced page in the Settings sidebar"), .pane(.advanced), icon: .wrenchAndScrewdriver),
    ]

    private static func classic(_ identifier: String, _ title: LocalizedStringResource,
                                _ location: SettingsClassicLocation, icon: SFSymbol? = nil) -> SettingsCategory {
        SettingsCategory(identifier: identifier, title: title, content: .classic(location), icon: icon)
    }

}
