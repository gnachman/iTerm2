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
            .page(GeneralStartupPage.self),
            .page(GeneralClosingPage.self),
            .page(GeneralPerformancePage.self),
            .page(GeneralScriptingPage.self),
            .page(GeneralSoftwareUpdatePage.self),
            .page(GeneralSettingsPage.self),
            .page(GeneralExperimentalPage.self),
        ]),
        .category("appearance", LocalizedStringResource("Settings.Navigation.Appearance", defaultValue: "Appearance", comment: "Title of the Appearance category in the Settings sidebar"), icon: .paintbrush, [
            .page(AppearanceGeneralPage.self),
            .page(AppearanceWindowsPage.self),
            .page(AppearanceTabsPage.self),
            .page(AppearancePanesPage.self),
            .page(AppearanceDimmingPage.self),
        ]),
        .category("profiles", LocalizedStringResource("Settings.Navigation.Profiles", defaultValue: "Profiles", comment: "Title of the Profiles category in the Settings sidebar"), icon: .personCropCircle, profileScoped: true, [
.page(ProfilesGeneralPage.self).sidebarGroup(0),
            .page(ProfilesColorsPage.self).sidebarGroup(1),
            .page(ProfilesBackgroundPage.self).visible(when: .profileType(.terminal)).sidebarGroup(1),
            .page(ProfilesTextPage.self).visible(when: .profileType(.terminal)).sidebarGroup(1),
            .page(ProfilesCursorPage.self).visible(when: .profileType(.terminal)).sidebarGroup(1),
            // Only browser profiles have web settings.
            .page(ProfilesWebPage.self).visible(when: .profileType(.browser)).sidebarGroup(1),
            .page(ProfilesUIElementsPage.self).sidebarGroup(1),
            .page(ProfilesWindowPage.self).sidebarGroup(2),
            .page(ProfilesTerminalPage.self).visible(when: .profileType(.terminal)).sidebarGroup(2),
            .page(ProfilesSessionPage.self).sidebarGroup(2),
            .page(ProfilesLogsPage.self).visible(when: .profileType(.terminal)).sidebarGroup(2),
            .page(ProfilesModifierKeysPage.self).visible(when: .profileType(.terminal)).sidebarGroup(3),
            .page(ProfilesKeyReportingPage.self).visible(when: .profileType(.terminal)).sidebarGroup(3),
            .page(ProfilesKeyBindingsPage.self).sidebarGroup(3),
            .page(ProfilesHotkeyPage.self).sidebarGroup(3),
            .page(ProfilesTriggersPage.self).sidebarGroup(4),
            .page(ProfilesSmartSelectionPage.self).visible(when: .profileType(.terminal)).sidebarGroup(4),
            .page(ProfilesSemanticHistoryPage.self).visible(when: .profileType(.terminal)).sidebarGroup(4),
            .page(ProfilesAutomaticSwitchingPage.self).visible(when: .profileType(.terminal)).sidebarGroup(4),
        ]),
        .category("keys", LocalizedStringResource("Settings.Navigation.Keys", defaultValue: "Keys", comment: "Title of the Keys category in the Settings sidebar"), icon: .keyboard, [
            .page(KeysKeyBindingsPage.self),
            .page(KeysNavigationShortcutsPage.self),
            .page(KeysHotkeyPage.self),
            .page(KeysRemapModifiersPage.self),
            .page(KeysSystemPage.self),
        ]),
        .category("pointer", LocalizedStringResource("Settings.Navigation.Pointer", defaultValue: "Pointer", comment: "Title of the Pointer category, for mouse and trackpad settings in the Settings sidebar"), icon: .cursorarrow, [
            .page(PointerGeneralPage.self),
            .page(PointerBindingsPage.self),
        ]),
        .page(ClipboardPage.self, icon: .docOnClipboard),
        // The classic window's Arrangements pane has these as tabs.
        .page(ArrangementsPage.self, icon: .rectangle3Group),
        .page(WorkgroupsPage.self, icon: .squareGrid2x2),
        // The classic window's Shortcuts pane has these as tabs.
        .page(ActionsPage.self, icon: .playCircle),
        .page(SnippetsPage.self, icon: .textQuote),
        .category("integrations", LocalizedStringResource("Settings.Navigation.Integrations", defaultValue: "Integrations", comment: "Title of the Integrations category (tmux, Shell and SSH Integration) in the Settings sidebar"), icon: .puzzlepieceExtension, [
            .page(IntegrationsTmuxPage.self),
            .page(IntegrationsShellPage.self),
            .page(IntegrationsSSHPage.self),
        ]),
        .category("ai", LocalizedStringResource("Settings.Navigation.AI", defaultValue: "AI", comment: "Title of the AI category in the Settings sidebar"), icon: .sparkles, [
            .page(AIGeneralPage.self),
            .page(AIPromptsPage.self),
            .page(AIFeaturesPage.self),
        ]),
        .page(AdvancedPage.self, icon: .wrenchAndScrewdriver),
    ]

    /// Edit Session's places (DECIDED 2026-12-01): Profiles' places at the top level, since it
    /// edits one session's profile with no list to choose from, with the session's own General
    /// page (its name, badge, titles and profile) in place of Profiles › General.
    static let editSessionTree: [SettingsCategory] = {
        guard let profiles = tree.first(where: { $0.identifier == "profiles" }),
              case .categories(let places) = profiles.content else {
            it_fatalError("No Profiles category")
        }
        let general = SettingsCategory.page(EditSessionGeneralPage.self).sidebarGroup(0)
        // A session's own copy of a profile has no hotkey window, as in the classic window, and
        // Windows & Tabs is only about new windows and tabs, so it would be empty.
        let omitted: Set<String> = ["profiles.general", ProfilesHotkeyPage.identifier, "profiles.window"]
        return ([general] + places.filter { !omitted.contains($0.identifier) }).map { place in
            var copy = place
            copy.isProfileScoped = true
            // Top-level places have icons, as in Settings.
            copy.icon = editSessionIcons[place.identifier]
            it_assert(copy.icon != nil, "No Edit Session icon for \(place.identifier)")
            return copy
        }
    }()

    private static let editSessionIcons: [String: SFSymbol] = [
        EditSessionGeneralPage.identifier: .gearshape,
        "profiles.colors": .paintpalette,
        "profiles.text": .textformat,
        ProfilesBackgroundPage.identifier: .photo,
        ProfilesCursorPage.identifier: .characterCursorIbeam,
        ProfilesWebPage.identifier: .globe,
        "profiles.terminal": .terminal,
        "profiles.session": .menubarRectangle,
        ProfilesUIElementsPage.identifier: .rectangleTopthirdInset,
        ProfilesLogsPage.identifier: .docText,
        ProfilesModifierKeysPage.identifier: .option,
        ProfilesKeyReportingPage.identifier: .keyboard,
        ProfilesKeyBindingsPage.identifier: .command,
        ProfilesAutomaticSwitchingPage.identifier: .arrowTriangleSwap,
        ProfilesTriggersPage.identifier: .bolt,
        ProfilesSemanticHistoryPage.identifier: .cursorarrowClick2,
        ProfilesSmartSelectionPage.identifier: .textCursor,
    ]


}
