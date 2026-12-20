//
//  SettingsPageCatalog.swift
//  iTerm2
//
//  Every converted Settings page, so code that has only an identifier (such as an Objective-C
//  view controller hosting a page in the classic window) can find its type.
//

import Foundation

enum SettingsPageCatalog {
    static let all: [SettingsPage.Type] = [
        PointerGeneralPage.self,
        AppearancePanesPage.self,
        ProfilesWebPage.self,
    ]

    /// Pages only the new Settings window shows, while the classic window keeps its own pane.
    static let newWindowOnly: [SettingsPage.Type] = [
        ProfilesColorsPage.self,
        ProfilesTextPage.self,
        ProfilesCursorPage.self,
        ProfilesBackgroundPage.self,
        ProfilesGeneralPage.self,
        ProfilesWindowPage.self,
        ProfilesTerminalPage.self,
        ProfilesSessionPage.self,
        ProfilesUIElementsPage.self,
        ProfilesLogsPage.self,
        ProfilesModifierKeysPage.self,
        ProfilesKeyReportingPage.self,
        ProfilesHotkeyPage.self,
        ProfilesAutomaticSwitchingPage.self,
        ProfilesTriggersPage.self,
        ProfilesSemanticHistoryPage.self,
        ProfilesSmartSelectionPage.self,
        ActionsPage.self,
        SnippetsPage.self,
        WorkgroupsPage.self,
        ProfilesKeyBindingsPage.self,
        KeysKeyBindingsPage.self,
        ArrangementsPage.self,
        AdvancedPage.self,
        PointerBindingsPage.self,
        AppearanceGeneralPage.self,
        AppearanceWindowsPage.self,
        AppearanceTabsPage.self,
        AppearanceDimmingPage.self,
        GeneralClosingPage.self,
        GeneralSoftwareUpdatePage.self,
        GeneralExperimentalPage.self,
        ClipboardPage.self,
        KeysNavigationShortcutsPage.self,
        KeysRemapModifiersPage.self,
        KeysSystemPage.self,
        GeneralStartupPage.self,
        GeneralPerformancePage.self,
        GeneralScriptingPage.self,
        IntegrationsTmuxPage.self,
        IntegrationsShellPage.self,
        IntegrationsSSHPage.self,
        GeneralSettingsPage.self,
        KeysHotkeyPage.self,
        AIFeaturesPage.self,
        AIPromptsPage.self,
        AIGeneralPage.self,
    ]

    static func page(identifier: String) -> SettingsPage.Type? {
        all.first { $0.identifier == identifier }
    }
}
