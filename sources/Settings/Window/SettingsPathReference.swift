//
//  SettingsPathReference.swift
//  iTerm2SharedARC
//
//  The places in Settings that text elsewhere in the app tells the user about (“You can change it
//  in …”). Text names one of these rather than a SettingsLocation of its own, so that every place
//  it names can be checked to exist in both Settings windows (SettingsPathReferenceTests), and so
//  that Objective-C can name one.
//

import AppKit

@objc(iTermSettingsPathReference)
enum SettingsPathReference: Int, CaseIterable {
    // Settings
    case gpuRendering
    case ligatures
    case transparency
    case verticalSpacing
    case confirmQuit
    case confirmQuitEvenIfThereAreNoWindows
    case confirmClosingMultipleSessions
    case promptBeforeClosing
    case physicalKeyBindings
    case clipboardAccess
    case clickToSelectCommand
    case triggersInInteractiveApps
    case pythonAPI
    case apiAuthentication
    case restoreWindowsToSameSpaces
    case aiModel
    case topBottomMargins
    case theme
    case nativeFullScreenWindows
    case browserDevNullMode
    case hotkeyWindowPinned
    case sessionEndAction
    case concurrentSessions
    case undoCloseTimeout
    case cursorGuide
    case tabColor
    case cursorBoost
    case minimumContrast
    case savePasteAndCommandHistory
    case nonASCIIFont
    case hotkeyWindowFloats
    case hotkeyDoubleTap
    case showTimestamps
    case promptPathClickOpensNavigator
    case tabSwitcher
    case tabBarLocation
    case showRichTabContent
    case configFolder

    // Controls
    case advancedGPUSettings
    case colorPresets
    case scriptingPermissions
    case manageAIModels
    case titleComponents
    case iconSetting
    case specialExceptions
    case createDedicatedHotkeyWindow

    // Pages
    case advanced
    case paneMargins
    case aiGeneral
    case aiPrompts
    case workgroups
    case profileGeneral
    case profileSession
    case profileWindow
    case profileModifierKeys
    case triggers
    case smartSelection
    case automaticProfileSwitching
    case keyBindings
    case settingsExportImport

    var location: SettingsLocation {
        switch self {
        case .gpuRendering: .setting(kPreferenceKeyUseMetal)
        case .ligatures: .setting(KEY_ASCII_LIGATURES)
        case .transparency: .setting(KEY_TRANSPARENCY)
        case .verticalSpacing: .setting(KEY_VERTICAL_SPACING)
        case .confirmQuit: .setting(kPreferenceKeyPromptOnQuit)
        case .confirmQuitEvenIfThereAreNoWindows: .setting(kPreferenceKeyPromptOnQuitEvenIfThereAreNoWindows)
        case .confirmClosingMultipleSessions: .setting(kPreferenceKeyConfirmClosingMultipleTabs)
        case .promptBeforeClosing: .setting(KEY_PROMPT_CLOSE)
        case .physicalKeyBindings: .setting(kPreferenceKeyLanguageAgnosticKeyBindings)
        case .clipboardAccess: .setting(kPreferenceKeyAllowClipboardAccessFromTerminal)
        case .clickToSelectCommand: .setting(kPreferenceKeyClickToSelectCommand)
        case .triggersInInteractiveApps: .setting(KEY_ENABLE_TRIGGERS_IN_INTERACTIVE_APPS)
        case .pythonAPI: .setting(kPreferenceKeyEnableAPIServer)
        case .apiAuthentication: .setting(kPreferenceKeyAPIAuthentication)
        case .restoreWindowsToSameSpaces: .setting(kPreferenceKeyRestoreWindowsToSameSpaces)
        case .aiModel: .setting(kPreferenceKeyAIModel)
        case .topBottomMargins: .setting(kPreferenceKeyTopBottomMargins)
        case .theme: .setting(kPreferenceKeyTabStyle)
        case .nativeFullScreenWindows: .setting(kPreferenceKeyLionStyleFullscreen)
        case .browserDevNullMode: .setting(KEY_BROWSER_DEV_NULL)
        case .hotkeyWindowPinned: .setting(KEY_HOTKEY_AUTOHIDE)
        case .sessionEndAction: .setting(KEY_SESSION_END_ACTION)
        case .concurrentSessions: .setting(kPreferenceKeyMaximumConcurrentTokenExecutions)
        case .undoCloseTimeout: .setting(KEY_UNDO_TIMEOUT)
        case .cursorGuide: .setting(KEY_USE_CURSOR_GUIDE)
        case .tabColor: .setting(KEY_USE_TAB_COLOR)
        case .cursorBoost: .setting(KEY_CURSOR_BOOST)
        case .minimumContrast: .setting(KEY_MINIMUM_CONTRAST)
        case .savePasteAndCommandHistory: .setting(kPreferenceKeySavePasteAndCommandHistory)
        case .nonASCIIFont: .setting(KEY_USE_NONASCII_FONT)
        case .hotkeyWindowFloats: .setting(KEY_HOTKEY_FLOAT)
        case .hotkeyDoubleTap: .setting(KEY_HOTKEY_ACTIVATE_WITH_MODIFIER)
        case .showTimestamps: .setting(KEY_TIMESTAMPS_VISIBLE)
        case .promptPathClickOpensNavigator: .setting(KEY_PROMPT_PATH_CLICK_OPENS_NAVIGATOR)
        case .tabSwitcher: .setting(kPreferenceKeyShowTabSwitcherWhenCyclingTabs)
        case .tabBarLocation: .setting(kPreferenceKeyTabPosition)
        case .showRichTabContent: .setting(KEY_SHOW_RICH_TAB_CONTENT)
        // An advanced setting.
        // Localization unneeded
        case .configFolder: .setting("PreferredBaseDir")

        case .advancedGPUSettings: .page(GeneralPerformancePage.identifier)
        case .colorPresets: .control("colors.presets")
        case .scriptingPermissions: .control("general.integrations.permissions")
        case .manageAIModels: .control("general.ai.manageModels")
        case .titleComponents: .control("general.titleComponents")
        case .iconSetting: .control("general.icon")
        case .specialExceptions: .control("text.specialExceptions")
        case .createDedicatedHotkeyWindow: .control("keys.hotkey.createDedicated")

        case .advanced: .page(AdvancedPage.identifier)
        case .paneMargins: .page(AppearancePanesPage.identifier)
        case .aiGeneral: .page(AIGeneralPage.identifier)
        case .aiPrompts: .page(AIPromptsPage.identifier)
        case .workgroups: .page(WorkgroupsPage.identifier)
        case .profileGeneral: .page(ProfilesGeneralPage.identifier)
        case .profileSession: .page(ProfilesSessionPage.identifier)
        case .profileWindow: .page(ProfilesWindowPage.identifier)
        case .profileModifierKeys: .page(ProfilesModifierKeysPage.identifier)
        case .triggers: .page(ProfilesTriggersPage.identifier)
        case .smartSelection: .page(ProfilesSmartSelectionPage.identifier)
        case .automaticProfileSwitching: .page(ProfilesAutomaticSwitchingPage.identifier)
        case .keyBindings: .page(KeysKeyBindingsPage.identifier)
        case .settingsExportImport: .page(GeneralSettingsPage.identifier)
        }
    }

    /// The path to show the user, for whichever Settings window is in use.
    var path: String {
        SettingsPath.string(for: location)
    }

    /// The path for text that may never be shown, such as a log line: like `path`, but without
    /// loading the classic window to find its names.
    var pathWithoutLoadingSettings: String {
        SettingsPath.string(for: location, in: .currentWithoutLoading)
    }

    /// The path in the new Settings window, for text on its own pages.
    var pathInNewWindow: String {
        SettingsPath.string(for: location, in: .new)
    }
}

extension SettingsPathReference {
    /// Advanced settings whose descriptions name a place in Settings, by their identifier
    /// (kAdvancedSettingIdentifier, the setting's name capitalized). Each one's description has a %@ for the path. The
    /// descriptions are built once and cached, and indexed for the classic window's search while
    /// it loads, so the path goes in only when a description is shown.
    static let advancedSettingDescriptionReferences: [String: SettingsPathReference] = [
        // Localization unneeded
        "HotkeyWindowFloatsAboveOtherWindows": .hotkeyWindowPinned,
        // Localization unneeded
        "ZippyTextDrawing": .ligatures,
        // Localization unneeded
        "TmuxWindowsShouldCloseAfterDetach": .sessionEndAction,
        // Localization unneeded
        "NeverWarnAboutMeta": .profileModifierKeys,
        // Localization unneeded
        "LimitSessionsProcessingOutput": .concurrentSessions,
        // Localization unneeded
        "DebugShowPromptMarkRangesInLegacyRenderer": .gpuRendering,
        // Localization unneeded
        "ShowDirtyRectsInLegacyRenderer": .gpuRendering,
    ]
}

extension SettingsPathObjC {
    @objc(pathToReference:)
    static func path(to reference: SettingsPathReference) -> String {
        reference.path
    }

    /// For text that may never be shown, such as a log line: doesn't load the classic window.
    @objc(pathWithoutLoadingSettingsToReference:)
    static func pathWithoutLoadingSettings(to reference: SettingsPathReference) -> String {
        reference.pathWithoutLoadingSettings
    }

    /// An advanced setting's description as shown: with the path to the place in Settings it
    /// names, if it names one.
    @objc(displayedDescriptionOfAdvancedSetting:description:)
    static func displayedDescription(ofAdvancedSetting identifier: String, description: String) -> String {
        guard let reference = SettingsPathReference.advancedSettingDescriptionReferences[identifier] else {
            return description
        }
        return String(format: description, reference.path)
    }

    /// An advanced setting's description as searched: with the path in the new window. That path
    /// is found without loading the classic window (whose search index includes these while it
    /// loads), and it doesn't change, so it's found once.
    @objc(searchableDescriptionOfAdvancedSetting:description:)
    static func searchableDescription(ofAdvancedSetting identifier: String, description: String) -> String {
        guard let path = advancedSettingPathsInNewWindow[identifier] else {
            return description
        }
        return String(format: description, path)
    }

    private static let advancedSettingPathsInNewWindow =
        SettingsPathReference.advancedSettingDescriptionReferences.mapValues(\.pathInNewWindow)
}
