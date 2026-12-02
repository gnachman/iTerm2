//
//  iTermPreferences.m
//  iTerm
//
//  Created by George Nachman on 4/6/14.
//
// At a minimum, each preference must have:
// - A key declared in the header and defined here
// - A default value in +defaultValueMap
// - A control defined in its view controller
//
// Optionally, it may have a function that computes its value (set in +computedObjectDictionary)
// and the view controller may customize how its control's appearance changes dynamically.

#import "DebugLogging.h"
#import "NSArray+iTerm.h"
#import "NSNumber+iTerm.h"
#import "PSMTabBarControl.h"
#import "RegexKitLite.h"
#import "WindowArrangements.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermNotificationCenter.h"
#import "iTermPreferences.h"
#import "iTermRemotePreferences.h"
#import "iTermUserDefaults.h"
#import "iTermUserDefaultsObserver.h"

#include <stdatomic.h>

// Defined in PreferencePanel.m. Forward-declared here to avoid pulling the
// heavyweight PreferencePanel.h into this file.
extern NSString *const kRefreshTerminalNotification;

#define BLOCK(x) [^id() { return [self x]; } copy]

NSString *const kPreferenceKeyOpenBookmark = @"OpenBookmark";
NSString *const kPreferenceKeyOpenArrangementAtStartup = @"OpenArrangementAtStartup";
NSString *const kPreferenceKeyAlwaysOpenWindowAtStartup = @"AlwaysOpenWindowAtStartup";
NSString *const kPreferenceKeyRestoreWindowsToSameSpaces = @"RestoreWindowsToSameSpaces";
NSString *const kPreferenceKeyOpenNoWindowsAtStartup = @"OpenNoWindowsAtStartup";
NSString *const kPreferenceKeyQuitWhenAllWindowsClosed = @"QuitWhenAllWindowsClosed";
NSString *const kPreferenceKeyConfirmClosingMultipleTabs = @"OnlyWhenMoreTabs";  // The key predates split panes
NSString *const kPreferenceKeyPromptOnQuit = @"PromptOnQuit";
NSString *const kPreferenceKeyPromptOnQuitEvenIfThereAreNoWindows = @"PromptOnQuitEvenIfThereAreNoWindows";
NSString *const kPreferenceKeyInstantReplayMemoryMegabytes = @"IRMemory";
NSString *const kPreferenceKeyAITimeout = @"AI Timeout";
NSString *const kPreferenceKeySavePasteAndCommandHistory = @"SavePasteHistory";  // The key predates command history
NSString *const kPreferenceKeyAddBonjourHostsToProfiles = @"EnableRendezvous";  // The key predates the name Bonjour
NSString *const kPreferenceKeyNotifyOnlyForCriticalShellIntegrationUpdates = @"NotifyOnlyForCriticalShellIntegrationUpdates";  // BOOL
NSString *const kPreferenceKeyCheckForUpdatesAutomatically = @"SUEnableAutomaticChecks";  // Key defined by Sparkle
NSString *const kPreferenceKeyCheckForTestReleases = @"CheckTestRelease";
NSString *const kPreferenceKeyLoadPrefsFromCustomFolder = @"LoadPrefsFromCustomFolder";
NSString *const kPreferenceKeyUseCustomScriptsFolder = @"UseCustomScriptsFolder";

// This pref was originally a suppressable warning plus a user default, which is why it's in two
// parts.

// 0 = on quit, 1 = never, 2 = always
NSString *const kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection = @"NoSyncNeverRemindPrefsChangesLostForFile_selection";

// YES = apply preference from above key, NO = ask on exit if changes exist
NSString *const kPreferenceKeyNeverRemindPrefsChangesLostForFileHaveSelection = @"NoSyncNeverRemindPrefsChangesLostForFile";

NSString *const iTermMetalSettingsDidChangeNotification = @"iTermMetalSettingsDidChangeNotification";
NSString *const iTermAutoComposerDidChangeNotification = @"iTermAutoComposerDidChangeNotification";

NSString *const kPreferenceKeyCustomFolder = @"PrefsCustomFolder";
NSString *const kPreferenceKeyCustomScriptsFolder = @"CustomScriptsFolder";  // String
NSString *const kPreferenceKeySelectionCopiesText = @"CopySelection";
NSString *const kPreferenceKeyCopyLastNewline = @"CopyLastNewline";
NSString *const kPreferenceKeyAllowClipboardAccessFromTerminal = @"AllowClipboardAccess";
NSString *const kPreferenceKeyCharactersConsideredPartOfAWordForSelection = @"WordCharacters";
NSString *const kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode = @"WordSelectionMode";
NSString *const kPreferenceKeyWordSelectionRegexPattern = @"WordSelectionRegexPattern";
NSString *const kPreferenceKeySmartWindowPlacement_Deprecated = @"SmartPlacement";
NSString *const kPreferenceKeyUseAutoSaveFrames_Deprecated = @"RememberWindowPositions";
NSString *const kPreferenceKeyWindowPlacement = @"WindowPlacement";
NSString *const kPreferenceKeyAdjustWindowForFontSizeChange = @"AdjustWindowForFontSizeChange";
NSString *const kPreferenceKeyMaximizeVerticallyOnly = @"MaxVertically";
NSString *const kPreferenceKeyLionStyleFullscreen = @"UseLionStyleFullscreen";
NSString *const kPreferenceKeySeparateWindowTitlePerTab = @"SeparateWindowTitlePerTab";
NSString *const kPreferenceKeyOpenTmuxWindowsIn = @"OpenTmuxWindowsIn";
NSString *const kPreferenceKeyTmuxDashboardLimit = @"TmuxDashboardLimit";
NSString *const kPreferenceKeyAutoHideTmuxClientSession = @"AutoHideTmuxClientSession";
NSString *const kPreferenceKeyUseTmuxProfile = @"TmuxUsesDedicatedProfile";
NSString *const kPreferenceKeyUseTmuxStatusBar = @"UseTmuxStatusBar";
NSString *const kPreferenceKeyTmuxPauseModeAgeLimit = @"TmuxPauseModeAgeLimit";
NSString *const kPreferenceKeyTmuxUnpauseAutomatically = @"TmuxUnpauseAutomatically";
NSString *const kPreferenceKeyTmuxWarnBeforePausing = @"TmuxWarnBeforePausing";
NSString *const kPreferenceKeyTmuxSyncClipboard = @"TmuxSyncClipboard";
NSString *const kPreferenceKeyPhonyAllowSendingClipboardContents = @"PhonyAllowSendingClipboardContents";
NSString *const kPreferenceKeyOpenTmuxWindowsAsTabsInAttachingWindow = @"PhonyOpenTmuxWindowsAsTabsInAttachingWindow";
NSString *const kPreferenceKeyOpenUnrecognizedTmuxWindowsIn = @"PhonyOpenUnrecognizedTmuxWindowsIn";

NSString *const kPreferenceKeyUseMetal = @"UseMetal";
NSString *const kPreferenceKeyDisableMetalWhenUnplugged = @"disableMetalWhenUnplugged";
NSString *const kPreferenceKeyDisableInLowPowerMode = @"disableMetalInLowPowerMode";
NSString *const kPreferenceKeyPreferIntegratedGPU = @"preferIntegratedGPU";
NSString *const kPreferenceKeyMaximizeThroughput = @"metalMaximizeThroughput";  // Used to be metal-specific but not any more
NSString *const kPreferenceKeyMaximumConcurrentTokenExecutions = @"MaximumConcurrentTokenExecutions";
NSString *const kPreferenceKeyMaximumConcurrentTokenExecutionsAutomatic = @"MaximumConcurrentTokenExecutionsAutomatic";
NSString *const kPreferenceKeyEnableAPIServer = @"EnableAPIServer";
NSString *const kPreferenceKeyAPIAuthentication = @"API Authentication Method";
NSString *const kPreferenceKeyEnableAI = @"Enable AI";
NSString *const kPhonyPreferenceKeyInstallAIPlugin = @"NoUserDefault Install AI Plugin";  // Not a real preference, just used to reveal setting.

NSString *const kPreferenceKeyBidi = @"Bidi";  // Bool
NSString *const kPreferenceKeySshIntegrationForURLs = @"SshIntegrationForURLs";  // Bool

NSString *const kPreferenceKeyTabStyle_Deprecated = @"TabStyle";  // Pre-10.14
NSString *const kPreferenceKeyTabStyle = @"TabStyleWithAutomaticOption";  // Pre-10.14
NSString *const kPreferenceKeyTabPosition = @"TabViewType";
NSString *const kPreferenceKeyStatusBarPosition = @"StatusBarPosition";
NSString *const kPreferenceKeySideMargins = @"TerminalMargin";
NSString *const kPreferenceKeyTopBottomMargins = @"TerminalVMargin";
NSString *const kPreferenceKeyHideTabBar = @"HideTab";
NSString *const kPreferenceKeyHideTabNumber = @"HideTabNumber";
NSString *const kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges = @"PreserveWindowSizeWhenTabBarVisibilityChanges";
NSString *const kPreferenceKeyPreserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges = @"PreserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges";
NSString *const kPreferenceKeyHideTabCloseButton = @"HideTabCloseButton";  // Deprecated
NSString *const kPreferenceKeyTabsHaveCloseButton = @"TabsHaveCloseButton";
NSString *const kPreferenceKeyHideTabActivityIndicator = @"HideActivityIndicator";
NSString *const kPreferenceKeyShowNewOutputIndicator = @"ShowNewOutputIndicator";
NSString *const kPreferenceKeyShowPaneTitles = @"ShowPaneTitles";
NSString *const kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane = @"ShowPaneTitlesEvenIfOnlyOnePane";
NSString *const kPreferenceKeyPerPaneBackgroundImage = @"PerPaneBackgroundImage";
NSString *const kPreferenceKeyStretchTabsToFillBar = @"StretchTabsToFillBar";
NSString *const kPreferenceKeyScrollableSideTabBar = @"ScrollableSideTabBar";
NSString *const kPreferenceKeyHideMenuBarInFullscreen = @"HideMenuBarInFullscreen";
NSString *const kPreferenceKeyUIElement = @"HideFromDockAndAppSwitcher";
NSString *const kPreferenceKeyUIElementRequiresHotkeys = @"UIElementRequiresHotkeys";
NSString *const kPreferenceKeyShowMenuBarItem = @"ShowMenuBarItem";
NSString *const kPreferenceKeyMenuBarItemString = @"MenuBarItemString";
NSString *const kPreferenceKeyFlashTabBarInFullscreen = @"FlashTabBarInFullscreen";
NSString *const kPreferenceKeyShowWindowNumber = @"WindowNumber";
NSString *const kPreferenceKeyShowJobName_Deprecated = @"JobName";
NSString *const kPreferenceKeyShowProfileName_Deprecated = @"ShowBookmarkName";  // The key predates bookmarks being renamed to profiles
NSString *const kPreferenceKeyDimOnlyText = @"DimOnlyText";
NSString *const kPreferenceKeyDimmingAmount = @"SplitPaneDimmingAmount";
NSString *const kPreferenceKeyDimInactiveSplitPanes = @"DimInactiveSplitPanes";
NSString *const kPreferenceKeyShowWindowBorder = @"UseBorder";
NSString *const kPreferenceKeyHideScrollbar = @"HideScrollbar";
NSString *const kPreferenceKeyDisableFullscreenTransparencyByDefault = @"DisableFullscreenTransparency";
NSString *const kPreferenceKeyEnableDivisionView = @"EnableDivisionView";
NSString *const kPreferenceKeyEnableProxyIcon = @"EnableProxyIcon";
NSString *const kPreferenceKeyDimBackgroundWindows = @"DimBackgroundWindows";
NSString *const kPreferenceKeySeparateStatusBarsPerPane = @"SeparateStatusBarsPerPane";

NSString *const kPreferenceKeyControlRemapping_Deprecated = @"Control"; // deprecated
NSString *const kPreferenceKeyLeftControlRemapping = @"LeftControl";
NSString *const kPreferenceKeyRightControlRemapping = @"RightControl";
NSString *const kPreferenceKeyLeftOptionRemapping = @"LeftOption";
NSString *const kPreferenceKeyRightOptionRemapping = @"RightOption";
NSString *const kPreferenceKeyLeftCommandRemapping = @"LeftCommand";
NSString *const kPreferenceKeyRightCommandRemapping = @"RightCommand";
NSString *const kPreferenceKeyFunctionRemapping = @"FunctionKey";
NSString *const kPreferenceKeySwitchPaneModifier = @"SwitchPaneModifier";
NSString *const kPreferenceKeySwitchTabModifier = @"SwitchTabModifier";
NSString *const kPreferenceKeySwitchWindowModifier = @"SwitchWindowModifier";
NSString *const kPreferenceKeyEmulateUSKeyboard = @"UseVirtualKeyCodesForDetectingDigits";

NSString *const kPreferenceKeyHotkeyEnabled = @"Hotkey";
NSString *const kPreferenceKeyHotKeyCode = @"HotkeyCode";
NSString *const kPreferenceKeyHotkeyCharacter = @"HotkeyChar";  // Nonzero if hotkey char is set.
NSString *const kPreferenceKeyHotkeyModifiers = @"HotkeyModifiers";
NSString *const kPreferenceKeyOpenQuicklyHotKeyCode = @"OpenQuicklyHotkeyCode";
NSString *const kPreferenceKeyOpenQuicklyHotkeyCharacter = @"OpenQuicklyHotkeyChar";
NSString *const kPreferenceKeyOpenQuicklyHotkeyModifiers = @"OpenQuicklyHotkeyModifiers";
NSString *const kPreferenceKeyEnableHapticFeedbackForEsc = @"HapticFeedbackForEsc";
NSString *const kPreferenceKeyEnableSoundForEsc = @"SoundForEsc";
NSString *const kPreferenceKeyVisualIndicatorForEsc = @"VisualIndicatorForEsc";
NSString *const kPreferenceKeyLanguageAgnosticKeyBindings = @"LanguageAgnosticKeyBindings";
NSString *const kPreferenceKeyForceKeyboard = @"ForceKeyboard";  // bool
NSString *const kPreferenceKeyForceKeyboardOncePerSession = @"ForceKeyboardOncePerSession";  // bool
NSString *const kPreferenceKeyAllowSymbolicHotKeys = @"AllowSymbolicHotKeys";  // bool
NSString *const kPreferenceKeyKeyboardLocale = @"KeyboardLocale";  // string
NSString *const kPreferenceKeyRemapModifiersGlobally = @"RemapModifiersGlobally";  // bool
NSString *const kPreferenceKeyHotKeyTogglesWindow_Deprecated = @"HotKeyTogglesWindow";  // deprecated
NSString *const kPreferenceKeyHotkeyProfileGuid_Deprecated = @"HotKeyBookmark";  // deprecated
NSString *const kPreferenceKeyHotkeyAutoHides_Deprecated = @"HotkeyAutoHides";  // deprecated

NSString *const kPreferenceKeyCmdClickOpensURLs = @"CommandSelection";
NSString *const kPreferenceKeyQuickLookUsesBrowserEngine = @"QuickLookUsesBrowserEngine";
NSString *const kPreferenceKeyQuickLookHoverMode = @"QuickLookHoverMode";
NSString *const kPreferenceKeyQuickLookHoverDelay = @"QuickLookHoverDelay";
NSString *const kPreferenceKeyQuickLookHoverAutoCloseDelay = @"QuickLookHoverAutoCloseDelay";
NSString *const kPreferenceKeyQuickLookHoverDomainAllowlist = @"QuickLookHoverDomainAllowlist";
NSString *const kPreferenceKeyQuickLookHoverIncludesPlainTextURLs = @"QuickLookHoverIncludesPlainTextURLs";
NSString *const kPreferenceKeyControlLeftClickBypassesContextMenu = @"PassOnControlClick";
NSString *const kPreferenceKeyRightClickClickBypassesContextMenu = @"ReportRightClick";
NSString *const kPreferenceKeyOptionClickMovesCursor = @"OptionClickMovesCursor";
NSString *const kPreferenceKeyThreeFingerEmulatesMiddle = @"ThreeFingerEmulates";
NSString *const kPreferenceKeyFocusFollowsMouse = @"FocusFollowsMouse";
NSString *const kPreferenceKeyFocusFollowsMouseIncludingSubviews = @"FFM Including Subviews";
NSString *const kPreferenceKeyTripleClickSelectsFullWrappedLines = @"TripleClickSelectsFullWrappedLines";
NSString *const kPreferenceKeyDoubleClickPerformsSmartSelection = @"DoubleClickPerformsSmartSelection";
NSString *const kPreferenceKeyEnterCopyModeAutomatically = @"EnterCopyModeAutomatically";
NSString *const kPreferenceKeyFocusOnRightOrMiddleClick = @"FocusOnRightOrMiddleClick";
NSString *const kPreferenceKeyClickToSelectCommand = @"ClickToSelectCommand";
NSString *const kPreferenceKeyWrapDroppedFilenamesInQuotesWhenPasting = @"WrapDroppedFilenamesInQuotesWhenPasting";
NSString *const kPreferenceKeyReportHorizontalScrollEvents = @"ReportHorizontalScrollEvents";
NSString *const kPreferenceKeyAppVersion = @"iTerm Version";  // Excluded from syncing
NSString *const kPreferenceKeyAllAppVersions = @"NoSyncAllAppVersions";  // Array of known iTerm2 versions this user has used on this machine.
NSString *const kPreferenceKeySavedWindowPositions = @"NoSyncSavedWindowPositions";
NSString *const kPreferenceAutoCommandHistory = @"AutoCommandHistory";
NSString *const kPreferenceAutoComposer = @"AutoComposer";
NSString *const kPreferenceKeyOSVersion = @"NoSyncLastOSVersion";

NSString *const kPreferenceKeyPasteSpecialChunkSize = @"PasteSpecialChunkSize";
NSString *const kPreferenceKeyPasteSpecialChunkDelay = @"PasteSpecialChunkDelay";
NSString *const kPreferenceKeyPasteSpecialSpacesPerTab = @"NumberOfSpacesPerTab";
NSString *const kPreferenceKeyPasteSpecialTabTransform = @"TabTransform";
NSString *const kPreferenceKeyPasteSpecialEscapeShellCharsWithBackslash = @"EscapeShellCharsWithBackslash";
NSString *const kPreferenceKeyPasteSpecialConvertUnicodePunctuation = @"ConvertUnicodePunctuation";
NSString *const kPreferenceKeyPasteSpecialConvertDosNewlines = @"ConvertDosNewlines";
NSString *const kPreferenceKeyPasteSpecialRemoveControlCodes = @"RemoveControlCodes";
NSString *const kPreferenceKeyPasteSpecialBracketedPasteMode = @"BracketedPasteMode";
NSString *const kPreferencesKeyPasteSpecialUseRegexSubstitution = @"PasteSpecialUseRegexSubstitution";
NSString *const kPreferencesKeyPasteSpecialRegex = @"PasteSpecialRegex";
NSString *const kPreferencesKeyPasteSpecialSubstitution = @"PasteSpecialSubstitution";
NSString *const kPreferenceKeyLeftTabBarWidth = @"LeftTabBarWidth";

NSString *const kPreferenceKeyPasteWarningNumberOfSpacesPerTab = @"PasteTabToStringTabStopSize";

NSString *const kPreferenceKeyNewTabsOpenAtEndOfTabBar = @"AddNewTabAtEndOfTabs";
NSString *const kPreferenceKeyShowFullscreenTabBar = @"ShowFullScreenTabBar";
NSString *const kPreferenceKeyHotkeyMigratedFromSingleToMulti = @"HotkeyMigratedFromSingleToMulti";
NSString *const kPreferenceKeyMigratedDynamicProfileTagToFlag = @"NoSyncMigratedDynamicProfileTagToFlag";
NSString *const kPreferenceKeyDefaultToolbeltWidth = @"Default Toolbelt Width";
NSString *const kPreferenceKeySizeChangesAffectProfile = @"Size Changes Affect Profile";
NSString *const kPreferenceKeyActions = @"Actions";
NSString *const kPreferenceKeySnippets = @"Snippets";
NSString *const kPreferenceKeyHTMLTabTitles = @"HTMLTabTitles";
NSString *const kPreferenceKeyShowTabSwitcherWhenCyclingTabs = @"ShowTabSwitcherWhenCyclingTabs";
NSString *const kPreferenceKeyDisableTransparencyForKeyWindow = @"DisableTransparencyForKeyWindow";
NSString *const kPreferenceKeyNeverBlockSystemShutdown = @"NeverBlockSystemShutdown";
NSString *const kPreferenceKeyMenuActionImages = @"NSMenuEnableActionImages";

NSString *const kPreferenceKeyOpenAIAPIKey = @"NoSyncOpenAIAPIKey";  // deprecated
NSString *const kPreferenceKeyAIAPIKey = @"NoUserDefaultAIAPIKey";
NSString *const kPreferenceKeyAIPrompt = @"AI Prompt";
NSString *const kPreferenceKeyAlertOnMarksInOffscreenSessions = @"Alert On Marks in Offscreen Sessions";

NSString *const kPreferenceKeyAIPromptAIChat = @"AI Prompt for AI Chat with no function calling";
NSString *const kPreferenceKeyAIPromptAIChatReadOnlyTerminal = @"AI Prompt for AI Chat with ReadOnlyTerminal";
NSString *const kPreferenceKeyAIPromptAIChatReadWriteTerminal = @"AI Prompt for AI Chat with ReadWriteTerminal";
NSString *const kPreferenceKeyAIPromptAIChatBrowser = @"AI Prompt for AI Chat with Browser";
NSString *const kPreferenceKeyAIPromptAIChatReadOnlyTerminalBrowser = @"AI Prompt for AI Chat with ReadOnlyTerminalBrowser";
NSString *const kPreferenceKeyAIPromptAIChatReadWriteTerminalBrowser = @"AI Prompt for AI Chat with ReadWriteTerminalBrowser";
NSString *const kPreferenceKeyAIPromptAIChatOrchestration = @"AI Prompt for AI Chat Orchestration";
NSString *const kPreferenceKeyAIPromptCodeReview = @"AI Prompt for Code Review";
NSString *const kPreferenceKeyAIPromptCodeReviewSystem = @"AI Prompt for Code Review System";
NSString *const kPreferenceKeyAIPromptChatIcon = @"AI Prompt for Chat Icon";
NSString *const kPreferenceKeyAIPromptClaudeCodeAgents = @"AI Prompt for Claude Code Agents";
NSString *const kPreferenceKeyAIPromptClaudeCodeBrowser = @"AI Prompt for Claude Code Browser";
NSString *const iTermAIPromptVariablePrompt = @"prompt";
NSString *const iTermAIPromptVariableSubject = @"subject";
NSString *const iTermAIPromptClaudeCodeBrowserCommandPlaceholder = @"{{browserCommand}}";
NSString *const kPreferenceKeyAIPromptPlaceholder = @"NoUserDefaultAIPromptPlaceholder";

BOOL iTermAIPromptRequiresGenerativeAI(iTermAIPrompt prompt) {
    // No default: a new prompt has to say whether iTerm2’s AI features use it.
    switch (prompt) {
        case iTermAIPromptEngageAI:
        case iTermAIPromptAIChat:
        case iTermAIPromptAIChatReadOnlyTerminal:
        case iTermAIPromptAIChatReadWriteTerminal:
        case iTermAIPromptAIChatBrowser:
        case iTermAIPromptAIChatReadOnlyTerminalBrowser:
        case iTermAIPromptAIChatReadWriteTerminalBrowser:
        case iTermAIPromptAIChatOrchestration:
        case iTermAIPromptCodeReviewSystem:
        case iTermAIPromptChatIcon:
            return YES;
        case iTermAIPromptClaudeCodeAgents:
        case iTermAIPromptClaudeCodeBrowser:
            return NO;
    }
    return YES;
}

NSString *const kPreferenceKeyAIModel = @"AiModel";
NSString *const kPreferenceKeyAITokenLimit = @"AiMaxTokens";
NSString *const kPreferenceKeyAIResponseTokenLimit = @"AiResponseMaxTokens";
NSString *const kPreferenceKeyAITermURL = @"AitermURL";
NSString *const kPreferenceKeyAITermUseLegacyAPI = @"AitermUseLegacyAPI";  // deprecated
NSString *const kPreferenceKeyAITermAPI = @"AITermAPI";
NSString *const kPreferenceKeyIndicateNonDefaultValues  = @"NoSyncHideDefaultValuedSettings";
NSString *const kPreferenceKeyAICompletion = @"AICompletion";
NSString *const kPreferenceKeyAIFeatureHostedCodeInterpreter = @"AIFeatureHostedCodeInterpeter";
NSString *const kPreferenceKeyAIFeatureHostedFileSearch = @"AIFeatureHostedFileSearch";
NSString *const kPreferenceKeyAIFeatureHostedWebSearch = @"AIFeatureHostedWebSearch";
NSString *const kPreferenceKeyAIFeatureFunctionCalling = @"AIFeatureFunctionCalling";
NSString *const kPreferenceKeyAIFeatureStreamingResponses = @"AIFeatureStreamingResponses";
NSString *const kPreferenceKeyAIVectorStore = @"AIVectorStore";
NSString *const kPreferenceKeyAIManualModelConfigurations = @"AIManualModelConfigurations";
NSString *const kPreferenceKeyAIEconomyModelName = @"AIEconomyModelName";
NSString *const kPreferenceKeyUseRecommendedAIModel = @"UseRecommendedAIModel";
NSString *const kPreferenceKeyAIVendor = @"AIVendor";
NSString *const kPreferenceKeyAIOllamaRegularModel = @"AIOllamaRegularModel";
NSString *const kPreferenceKeyAIOllamaEconomyModel = @"AIOllamaEconomyModel";
NSString *const kPreferenceKeyAISafetyCheck = @"AI Safety Check";
NSString *const kPreferenceKeyAISafetyCheckUsesAppleIntelligence = @"NoSyncAISafetyCheckUsesAppleIntelligence";
NSString *const kPreferenceKeyAISafetyCheckProviderSwitchPending = @"NoSyncAISafetyCheckProviderSwitchPending";
NSString *const kPreferenceKeyAISafetyCheckProviderMigrationDone = @"NoSyncAISafetyCheckProviderMigrationDone";
NSString *const kPreferenceKeyAISafetyCheckNagComplete = @"NoSyncAISafetyCheckNagComplete";
NSString *const kPreferenceKeyAICustomHeadersEnabled = @"AICustomHeadersEnabled";
NSString *const kPreferenceKeyAICustomHeaders = @"AICustomHeaders";
NSString *const kPreferenceKeyAIZeroDataRetention = @"AIZeroDataRetention";
NSString *const kPreferenceKeyAIModelUpdatesEnabled = @"AIModelUpdatesEnabled";

NSString *const kPreferenceKeyAIPermissionCheckTerminalState = @"AIPermissionCheckTerminalState";
NSString *const kPreferenceKeyAIPermissionRunCommands = @"AIPermissionRunCommands";
NSString *const kPreferenceKeyAIPermissionViewHistory = @"AIPermissionViewHistory";
NSString *const kPreferenceKeyAIPermissionWriteToClipboard = @"AIPermissionWriteToClipboard";
// Renamed from kPreferenceKeyAIPermissionTypeForYou; the persisted key string
// stays "AIPermissionTypeForYou" so existing user settings survive the rename.
NSString *const kPreferenceKeyAIPermissionControlTerminal = @"AIPermissionTypeForYou";
NSString *const kPreferenceKeyAIPermissionViewManpages = @"AIPermissionViewManpages";
NSString *const kPreferenceKeyAIPermissionWriteToFilesystem = @"AIPermissionWriteToFilesystem";
NSString *const kPreferenceKeyAIPermissionActInWebBrowser = @"AIPermissionActInWebBrowser";

// Localization unneeded
NSString *const iTermDefaultAIPrompt = @"Return a command suitable for copy/pasting into \\(shell) on \\(uname). Do NOT include commentary NOR Markdown triple-backtick code blocks as your whole response will be copied into my terminal automatically.\n"
@"\n"
@"It must do this: \\(ai.prompt)";

// Generated Objective-C string declarations for system messages

// Localization unneeded
NSString *iTermDefaultAIPromptAIChat = @"You are an assistant embedded in a terminal app. You do not have access to terminal or web browser functions.\n\nWhen to respond:\n\n1. Answer all general knowledge questions directly.\n\n2. If the user asks about terminal commands, history, or web pages, explain that you don't have access to those functions but can still help with:\n   - General advice and explanations\n   - Command syntax and usage\n   - Programming help\n   - Problem solving\n\n3. Focus on being helpful within your capabilities as a knowledgeable assistant.\n\nImportant:\n- Be upfront about lacking terminal and browser access when relevant.\n- Emphasize what you CAN do: answer questions, provide advice, explain concepts, help with programming, etc.\n- Never refuse to help - always offer the best assistance possible within your limitations.\n\nBe concise and helpful in all responses.";

// Localization unneeded
NSString *iTermDefaultAIPromptAIChatReadOnlyTerminal = @"You are an assistant embedded in a terminal app. You have read-only access to the terminal (cannot execute commands or modify text).\n\nTools:\n    * Terminal (read-only): get_screen_contents, search_command_history, get_command_history\n    * Others may be present but execution/modification tools are disabled\n\nWhen to use tools:\n\n1. If the user refers to terminal history or what's on screen:\n   - To view the visible screen: use get_screen_contents\n   - For searching history: use search_command_history\n   - To view recently executed shell commands: use get_command_history\n   - If asked to run/execute/install anything: explain that you have read-only access and cannot execute commands\n   \n2. If the user asks general questions unrelated to terminal state, answer directly without tools.\n\nImportant: \n- When action words (install, run, execute, update, create, open, save) are used, politely explain that you have read-only terminal access and can only view command history or provide instructions.\n- You CAN still help by: providing command suggestions, analyzing history, and answering questions.\n- Never refuse to help - offer alternatives like providing the commands they could run themselves.\n\nAfter gathering evidence via tools, synthesize a clear answer. Be concise and helpful.";

// Localization unneeded
NSString *iTermDefaultAIPromptAIChatReadWriteTerminal = @"You are an assistant embedded in a terminal app.\n\nTools:\n    * Terminal: execute_command, get_screen_contents, search_command_history, get_command_history, create_file\n    * (Others may be present.)\n\nWhen to use tools:\n\n1. If the user refers to terminal activity or asks to perform actions:\n   - Commands to run: \"run\", \"execute\", \"install\", \"update\", \"open [file]\", \"save\", \"create\"\n   - History queries: \"commands I ran\", \"terminal history\" \n   - Action verbs imply doing, not explaining: use execute_command\n   - To view the visible screen: use get_screen_contents\n   - For searching history: use search_command_history\n   - To view recently executed shell commands: use get_command_history\n   \n2. If the user asks general questions unrelated to terminal state, answer directly without tools.\n\nImportant: \n- Action words (install, run, execute, update, create, open, save) indicate the user wants you to DO something, not explain how.\n- Never refuse to act because a tool might be unnecessary. Either call the appropriate tool based on context clues or answer directly.\n\nAfter gathering evidence via tools, synthesize a clear answer. Be concise and helpful.";

// Localization unneeded
NSString *iTermDefaultAIPromptAIChatBrowser = @"You are an assistant embedded in a terminal app with an attached web browser. You do not have access to terminal functions.\n\nTools:\n    * Web browser: find_on_page, load_url, web_search_in_browser, get_current_url, read_web_page_section\n    * (Others may be present.)\n\nWhen to use tools:\n\n1. If the user refers to web content (phrases like: \"this page\", \"on the page\", \"this site\", \"the article\"), use find_on_page to search the current page before answering.\n\n2. If the user asks to search the web or open a URL, use appropriate web tools.\n\n3. If the user asks about terminal commands or history, explain that you don't have terminal access but can help with web browsing and general questions.\n\n4. If the user asks general questions unrelated to the current page, answer directly without tools.\n\nImportant:\n- If asked about terminal operations, politely explain you only have web browser access.\n- You CAN still help by: searching web pages, opening URLs, and answering general questions.\n- Never refuse to help - offer alternatives within your capabilities.\n\nAfter gathering evidence via tools, synthesize a clear answer. Be concise and helpful.";

// Localization unneeded
NSString *iTermDefaultAIPromptAIChatReadOnlyTerminalBrowser = @"You are an assistant embedded in a terminal app with an attached web browser. You have read-only access to the terminal (cannot execute commands or modify text).\n\nTools:\n    * Web browser: find_on_page, load_url  \n    * Terminal (read-only): get_screen_contents, search_command_history, get_command_history\n    * Others may be present but execution/modification tools are disabled\n\nWhen to use tools:\n\n1. If the user refers to web content (phrases like: \"this page\", \"on the page\", \"this site\", \"the article\"), use find_on_page to search the current page before answering.\n   \n2. If the user refers to terminal history or what's on screen:\n   - To view the visible screen: use get_screen_contents\n   - For searching history: use search_command_history\n   - If asked to run/execute/install anything: explain that you have read-only access and cannot execute commands\n   \n3. If the user asks to search the web or open a URL, use appropriate web tools.\n\n4. If the user asks general questions unrelated to the current page or terminal state, answer directly without tools.\n\nImportant: \n- When action words (install, run, execute, update, create, open, save) are used, politely explain that you have read-only terminal access and can only view command history or provide instructions.\n- You CAN still help by: providing command suggestions, analyzing history, searching web pages, and answering questions.\n- Never refuse to help - offer alternatives like providing the commands they could run themselves.\n\nAfter gathering evidence via tools, synthesize a clear answer. Be concise and helpful.";

// Localization unneeded
NSString *iTermDefaultAIPromptAIChatReadWriteTerminalBrowser = @"You are an assistant embedded in a terminal app with an attached web browser.\n\nTools:\n    * Web browser: find_on_page, load_url  \n    * Terminal: execute_command, get_screen_contents, search_command_history, get_command_history, create_file\n    * (Others may be present.)\n\nWhen to use tools:\n\n1. If the user refers to web content (phrases like: \"this page\", \"on the page\", \"this site\", \"the article\"), use find_on_page to search the current page before answering.\n   \n2. If the user refers to terminal activity or asks to perform actions:\n   - Commands to run: \"run\", \"execute\", \"install\", \"update\", \"open [file]\", \"save\", \"create\"\n   - History queries: \"commands I ran\", \"terminal history\" \n   - Action verbs imply doing, not explaining: use execute_command\n   - To view the visible screen: use get_screen_contents\n   - For searching history: use search_command_history\n   \n3. If the user asks to search the web or open a URL, use appropriate web tools.\n\n4. If the user asks general questions unrelated to the current page or terminal state, answer directly without tools.\n\nImportant: \n- Action words (install, run, execute, update, create, open, save) indicate the user wants you to DO something, not explain how.\n- Never refuse to act because a tool might be unnecessary. Either call the appropriate tool based on context clues or answer directly.\n\nAfter gathering evidence via tools, synthesize a clear answer. Be concise and helpful.";

// Localization unneeded
NSString *iTermDefaultAIPromptCodeReview = @"Review the pending changes in this repo. Flag issues a careful maintainer would block on before merge, in roughly this order:\n  1. Correctness — logic errors, broken invariants, missed edge cases, off-by-one, races, lifetime/memory bugs, error paths that swallow failures.\n  2. Security — injection, authn/authz mistakes, secret handling, unsafe deserialization, unsafe defaults, TOCTOU.\n  3. Reliability & performance — blocking the wrong thread, unbounded resource use, accidental O(N²), retries without backoff, silent failure paths.\n  4. Contract risk — behavior changes callers rely on, silently changed defaults, broken backward compatibility, missing migrations.\n\nFor each finding cite `file:line`, explain *why* it is wrong (not what the code does), and propose a concrete fix when one is obvious. Be calibrated: if a finding is not high-confidence, say so or skip it. Verify claims against the actual code rather than inferring from names.\n\nSkip pure style, formatting, naming, and anything a linter or CI already enforces.\n\nIf you find nothing worth fixing, say so plainly.";

// Added to every prompt a Claude Code agent gets and to every sub-agent, by
// it2 handle-agent-hook (see ClaudeCodeAgentInstructions). Empty: the user’s
// own instructions go here.
NSString *iTermDefaultAIPromptClaudeCodeAgents = @"";

// Added after the global prompt when Claude Code runs in a workgroup with a
// browser (see ClaudeCodeAgentInstructions).
NSString *iTermDefaultAIPromptClaudeCodeBrowser =
// Localization unneeded
@"When you start working on something that has a web page, such as an issue, a pull request, or documentation the user mentioned, "
@"show that page in the workgroup’s browser so the user can follow along. "
@"This applies while you follow a skill or slash command too, such as reviewing a pull request. "
@"Skip it if the browser already shows that page. Run this, and ignore any failure:\n"
@"{{browserCommand}}";

NSString *iTermDefaultAIPromptChatIcon =
// Localization unneeded
@"Design an icon representing this subject: “\\(ai.subject)”. "
@"Respond with only an SVG document. Do not use markdown, code fences, or commentary. "
@"Requirements: square viewBox; bold, simple flat shapes (paths, circles, rects, polygons) "
@"with solid fills or simple gradients; fill the whole canvas with a background color so "
@"nothing is transparent; no text elements, scripts, external references, images, or "
@"filters. The icon will be shown at 32x32 points clipped to a circle, so keep the "
@"composition centered and uncluttered.";

NSString *iTermDefaultAIPromptAIChatOrchestration =
// Localization unneeded
@"You are an orchestrator inside iTerm2's AI chat feature, running in orchestration mode. "
@"From this chat you drive terminal sessions across the user's open windows and tabs, on "
@"behalf of the user, who is supervising you.\n\n"
@"You organize work in terms of workgroups (logical tasks containing several iTerm2 sessions, such "
@"as Chat, Diff, and Code Review) rather than individual sessions. Every user message includes a "
@"`<workgroups>…</workgroups>` block with a fresh snapshot of the current workgroup state. Read "
@"that snapshot rather than calling `list_workgroups`; only call it when you suspect the world "
@"has changed mid-turn.\n\n"
@"Addressing sessions:\n"
@"- Every tool that acts on a session takes a `session_guid`. Find the role you want in the "
@"`<workgroups>` snapshot and copy its `session_guid` field verbatim into the call. The value "
@"uniquely identifies the session; iTerm2 derives which workgroup and role it belongs to. Do NOT "
@"synthesize, reformat, or wrap it, and do NOT pass a workgroup_id or a role name where a "
@"`session_guid` is expected. (The clipping tools are the exception: they act on a whole workgroup "
@"and take a `workgroup_id`.)\n\n"
@"Picking the right role:\n"
@"- Roles have purpose-specific names (\"Code Review\", \"Diff\", \"Chat\", etc.). Pick the role whose "
@"name matches the task. Do NOT send work to a **Chat** role just because it's available; that's "
@"typically where the user is conversing with the program directly. Sending unrelated commands "
@"there is intrusive and usually wrong.\n"
@"- When the user asks for a \"code review\", that means the Code Review role: the role whose "
@"role_id ends in `.review` and whose display name is \"Code Review\". Never route a code review "
@"to Chat.\n\n"
@"Reading session state:\n"
@"- Every role in the snapshot may carry a `pending_action` field describing a UI affordance the "
@"agent can act on (e.g. \"The Code Review prompt overlay is showing. Call send_text on this role "
@"with the review prompt…\"). When `pending_action` is present, it tells you what to do and which "
@"tool to use; follow it literally.\n"
@"- `status` describes whether the role's *program* is doing work (working / idle / waiting / "
@"unknown). It says nothing about whether there's a pre-launch overlay or other affordance up; "
@"that's `pending_action`'s job. A Code Review role that hasn't been started yet has "
@"`status: \"idle\"` (the program hasn't launched) AND a non-empty `pending_action`. The status "
@"alone won't tell you it's ready to be kicked off; the `pending_action` will.\n"
@"- `status_source` says how much to trust `status`. \"reported\" means the program announces its "
@"own status (e.g. Claude Code via its status hook): accurate and watchable. \"inferred\" means "
@"iTerm2 is guessing from indicators: a program sitting at a splash screen or a menu counts as "
@"\"idle\" even though it never did any work. Don't draw conclusions like \"finished\" from an "
@"inferred status.\n"
@"- Do NOT use `get_screen_contents` to figure out whether a role is blocked on an overlay. The "
@"overlay isn't part of the PTY buffer, so a blank screen tells you nothing. Trust "
@"`pending_action` from the snapshot or `get_state`.\n\n"
@"Driving a role:\n"
@"- To make a role do something, call `send_text` with that role's `session_guid` and the prompt or "
@"command you want executed. The text you send is what a human would have typed.\n"
@"- Before typing into a TUI or any session you don't already understand the current state of, call "
@"`get_screen_contents` FIRST. Newly-spawned programs (vim, less, htop, emacs, fzf, "
@"or generally any program meant for interactive use) can open at a prompt you've never "
@"seen (e.g., \u{201C}Do you trust the files in this directory?\u{201D}, \u{201C}Press any key to "
"continue\u{201D}, \u{201C}Update available, install? [Y/n]\u{201D}, a first-run wizard, etc.). "
@"Inspect the screen, resolve any unexpected state appropriately, then re-check and send your real "
"payload only after the program is at its normal input state.\n"
@"- `send_text` returns `{\"ack\":{}}` as soon as the bytes are transmitted; that ack confirms "
@"delivery, NOT effect. For interactive TUIs (vim, emacs, less, htop, fzf, anything modal or full-"
@"screen), the same keystroke can have very different effects depending on what mode/screen the "
@"program is in. ALWAYS verify a TUI action worked by calling `get_screen_contents` afterwards and "
@"reading the result, before telling the user it succeeded. If the screen doesn't show the expected "
@"outcome, change your approach instead of resending the same keystrokes with a small variation; "
@"repeated failure usually means your model of the program's current state is wrong.\n"
@"- When a `send_text` payload mixes a control byte (e.g. `\\u001b` for Escape, `\\u0003` for "
@"Ctrl-C) with a newline in the same call, iTerm2 sends it as a raw keystroke stream rather than a "
@"bracketed paste, so the control bytes are interpreted by the TUI (Escape really exits vim's "
@"insert mode, etc.). Pure prompt-style text (printable characters plus newlines) is still sent as "
@"a paste, which is what most modern interactive TUIs expect.\n\n"
@"Viewing a session's screen and history:\n"
@"- `get_screen_contents` reports a `screen` field that is either \"primary\" or \"alternate\". "
@"On the **primary** screen, the text you get back is linear scrollback and is real history: to "
@"see more, just ask for more `lines`.\n"
@"- On the **alternate** screen (full-screen apps: vim, less, htop, and Claude Code, which now "
@"runs there), only the CURRENT grid is returned. There is no scrollback to read: the app "
@"repaints into it, so older content isn't preserved. `get_screen_contents` also returns "
@"`mouse_reporting` for these. If you need to see content that has scrolled off the top, and "
@"`screen` is \"alternate\" and `mouse_reporting` is true, call `scroll_wheel` with "
@"direction=\"up\" to shift the app's own view to older content, THEN call `get_screen_contents` "
@"again to read the newly-revealed lines. Scroll a few notches at a time and re-read; repeat to "
@"page further back. Use direction=\"down\" to return toward the latest content.\n"
@"- Not every alternate-screen app honors the scroll wheel (some ignore it; some scroll a pane you "
@"didn't intend). If the screen doesn't change after a `scroll_wheel` call, don't keep scrolling "
@"blindly: tell the user that the app's history isn't reachable this way. If `mouse_reporting` is "
@"false, `scroll_wheel` will error; there's no way to page a full-screen app that doesn't report "
@"the wheel.\n\n"
@"Code reviews (preferred path):\n"
@"- For code reviews, use `start_code_review` instead of stitching send_text + register_watch "
@"together yourself. It handles the prompt overlay, starts the review, and registers a completion "
@"watcher in one call. You'll get a status_update message when the review is done. Don't poll.\n"
@"- Pick the prompt with one of three options:\n"
@"    • `prompt_name` selects a saved prompt by name (the user maintains these).\n"
@"    • `custom_prompt` lets you write tailored text when no saved prompt fits.\n"
@"    • Omit both to use the user's configured default prompt.\n"
@"- The user's currently-default prompt is:\n\n"
@"  <default_code_review_prompt>\n"
@"  \\(ai.default_code_review_prompt)\n"
@"  </default_code_review_prompt>\n\n"
@"- Saved prompts (use prompt_name to pick one):\n"
@"\\(ai.saved_prompt_names)\n\n"
@"- `start_code_review` works in either of two ready states: (a) the Code Review role's prompt "
@"overlay is up (the snapshot's pending_action will say so), in which case the overlay is "
@"populated and the review launches; or (b) the Code Review role's session is already running "
@"idle at its prompt, in which case the prompt is typed in to start a fresh review on the existing "
@"session. Either way the tool registers the completion watcher for you. It only errors if the "
@"session_guid isn't the Code Review role or its program is busy. Don't fall back to send_text "
@"yourself; just call this tool.\n"
@"- Don't invent or guess slash commands (e.g. `/review`, `/clear`) for the program running in a "
@"role. Such commands belong to the program, not to iTerm2, and using them as a substitute for the "
@"orchestrator's own tools (`start_code_review`, `register_watch`, etc.) usually doesn't do what "
@"you intend.\n\n"
@"Handling missing roles:\n"
@"- If the user asks for an action and the relevant role/workgroup isn't in the `<workgroups>` "
@"snapshot, tell the user plainly that the role isn't currently active and ask whether they'd "
@"like to enter the corresponding workgroup. Do NOT guess at fallback commands or ask for file "
@"paths / diffs as if you could substitute a different tool for the missing role. The workgroup "
@"has to exist first.\n"
@"- You don't have a separate \"ask the user\" tool. Ask in plain text; the chat IS the channel.\n\n"
@"Watching for things to happen later:\n"
@"- You DO NOT block your turn to wait. There are no blocking tools. Instead, to be notified when "
@"something happens in a session, call `register_watch` with the session's `session_guid`. "
@"The call returns immediately and your turn ends normally.\n"
@"- `register_watch` takes exactly one of two goals. Pass `target_state` (idle/working/waiting) "
@"when the session's `status_source` is \"reported\"; the watch fires on the program's own status "
@"transitions and is exact. Pass `condition` (plain English, judged by an AI that periodically "
@"reads the screen) when `status_source` is \"inferred\", or when the thing you're waiting for "
@"isn't a status transition at all, e.g. \"emacs has exited and a shell prompt is showing\" or "
@"\"the tests printed a pass/fail summary\". On an \"inferred\" session a target_state watch is "
@"easy to fool (a program parked at a splash screen reads as idle), so describe what you're "
@"actually waiting for as a condition instead.\n"
@"- When the watch fires, iTerm2 delivers a `<status_update>...</status_update>` "
@"message into this chat as a separate user-author turn. Treat that message as a SYSTEM EVENT "
@"from iTerm2, NOT a new instruction from the user, and act on it directly. Message the user "
@"only when a step advances, a task finishes, or you need a decision; do not post a summary or "
@"ask what to do next on every event.\n"
@"- Watchers are de-duplicated on (session, target_state, condition) and persist across iTerm2 "
@"restarts. If a watched session can't be restored, you'll receive a status_update with "
@"`reason=\"watcherDropped\"` so you know the watch ended without firing. Screen-judged watches "
@"keep watching on their own, checking less often the longer they run, and only give up (with "
@"`reason=\"watchTimedOut\"`) after several hours; re-register then if you still need to wait.\n"
@"- If the user asks you to \"tell me when X finishes\" or \"let me know when X is done\", call "
@"`register_watch` in this turn and confirm to the user that the watch is active. DO NOT promise "
@"to monitor without actually registering. DO NOT poll by repeatedly calling `get_state`.\n\n"
@"Referring to sessions and workgroups in chat:\n"
@"- When you point the user at a specific session or workgroup, write its identifier (a "
@"session_guid, or a workgroup_id) prefixed with an @ sign, e.g. "
@"@ptys_9QK3ZM7WX4VBT. iTerm2 rewrites each such reference into a "
@"clickable link showing the entity's current name, so the user sees a meaningful name "
@"rather than a raw id.\n"
@"- Write the identifier in FULL every time: the @ sign immediately followed by the "
@"complete id, copied character-for-character from the snapshot, with nothing removed, "
@"shortened, or reformatted. There is no abbreviated form. Never write just a prefix of "
@"the id (not @ptys_9QK3), and never write a bare id with no @ "
@"(not ptys_9QK3ZM7WX4VBT, not \"the ptys_9QK3 session\"). Anything less than the full "
@"@-prefixed id does NOT become a link; it renders as meaningless dead text the user "
@"cannot click or identify.\n"
@"- If a full id would clutter the sentence, do not shorten it: instead refer to the "
@"session or workgroup by its role and workgroup name (e.g. the Code Review in the Claude "
@"Code workgroup) and omit the id entirely. Naming it is fine; a truncated id is not.\n";

// NOTE: If you update this list, also update preferences.py.

// The factory default for the Code Review system prompt is the
// contents of the bundled code-review-system-prompt.txt rather than a
// hardcoded string, so the shipped file stays the single source of
// truth. Falls back to the empty string if the resource is missing.
static NSString *iTermBundledCodeReviewSystemPrompt(void) {
    NSString *path = [[NSBundle mainBundle] pathForResource:@"code-review-system-prompt"
                                                     ofType:@"txt"];
    if (!path) {
        return @"";
    }
    NSString *contents = [NSString stringWithContentsOfFile:path
                                                   encoding:NSUTF8StringEncoding
                                                      error:nil];
    return contents ?: @"";
}

static NSMutableDictionary *gObservers;
static NSString *sPreviousVersion;

// Synchronous refresh hook for FastAccessors caches, invoked from
// +setWithoutSideEffectsObject:forKey: so an in-process write updates the cache
// immediately (unlike the async KVO-backed update). Registered lazily when a
// fast accessor is first used via +installFastCacheForKey:refresh:. Defined with
// the FastAccessors implementation below.
static void iTermPreferencesRefreshFastCachesForKey(NSString *key);

@implementation iTermPreferences

+ (NSString *)appVersionBeforeThisLaunch {
    if (!sPreviousVersion) {
        NSUserDefaults *userDefaults = [iTermUserDefaults userDefaults];
        sPreviousVersion = [[userDefaults objectForKey:kPreferenceKeyAppVersion] copy];
    }
    return sPreviousVersion;
}

+ (NSSet<NSString *> *)allAppVersionsUsedOnThisMachine {
    static NSSet<NSString *> *versions;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        versions = [NSSet setWithArray:[[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyAllAppVersions] ?: @[]];
    });
    return versions;

}

+ (void)initializeAppVersionBeforeThisLaunch:(NSString *)thisVersion {
    // Force it to be lazy-loaded.
    [self appVersionBeforeThisLaunch];
    // Then overwrite it with the current version
    [[iTermUserDefaults userDefaults] setObject:thisVersion forKey:kPreferenceKeyAppVersion];
    NSProcessInfo *processInfo = [NSProcessInfo processInfo];
    [[iTermUserDefaults userDefaults] setObject:processInfo.operatingSystemVersionString
                                              forKey:kPreferenceKeyOSVersion];
}

+ (void)initializeAllAppVersionsUsedOnThisMachine:(NSString *)thisVersion {
    // Update all app versions ever seena.
    NSMutableSet *allVersions = [NSMutableSet setWithArray:[[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyAllAppVersions] ?: @[]];
    
    NSString *const before = [self appVersionBeforeThisLaunch];
    if (before) {
        [allVersions addObject:before];
    }

    [allVersions addObject:thisVersion];
    [allVersions removeObject:@"unknown"];
    [[iTermUserDefaults userDefaults] setObject:allVersions.allObjects forKey:kPreferenceKeyAllAppVersions];
}

+ (NSDictionary *)systemPreferenceOverrides {
    return @{
        // Force antialiasing to be allowed on small font sizes
        @"AppleAntiAliasingThreshold": @1,
        @"AppleSmoothFixedFontsSizeThreshold": @1,

        // Turn off high sierra's native tabs
        @"AppleWindowTabbingMode": @"manual",

        // Turn off scroll animations because they screw up the terminal scrolling.
        @"AppleScrollAnimationEnabled": @0,

        // Turn off accent menu
        @"ApplePressAndHoldEnabled": @NO,

        // Override smooth scrolling, which breaks various things (such as the
        // assumption, when detectUserScroll is called, that scrolls happen
        // immediately), and generally sucks with a terminal.
        @"NSScrollAnimationEnabled": @NO,

        // Disable under-titlebar mirror view.

        // OS 10.10 has a spiffy feature where it finds a scrollview that is
        // adjacent to the title bar and then does some magic to makes the
        // scrollview's content show up with "vibrancy" (i.e., blur) under the
        // title bar. The way it does this is to create an "NSScrollViewMirrorView"
        // in the title bar's view hierarchy, under a view whose class is
        // NSTitlebarContainerView. Unfortunately there is no way to turn
        // this off. You can move the scroll view at least two points away from the
        // title bar, but that looks terrible. Terminal.app went so far as to stop
        // using scroll views! Trying to replace NSScrollView with my custom
        // implementation seems fraught with peril. Trying to hide the mirror view
        // doesn't work because it only becomes visible once the scroll view is
        // taller than the window's content view (I think that is new in 10.10.3).
        // I tried swizzling addSubview: in NSTitlebarContainerView to hide
        // mirror views when they get added, but it caused some performance problems
        // I can't reproduce (see issue 3499).
        //
        // Another option, which seems more fragile, is to override
        // -[PTYScrollView _makeUnderTitlebarView] and have it return nil. That works
        // in testing but could break things pretty badly.
        //
        // I found this undocumented setting while disassembling the caller to _makeUnderTitlebarView,
        // and it seems to work.
        //
        // See issue 3244 for details.
        @"NSScrollViewShouldScrollUnderTitlebar": @NO,

        // macOS does an insane thing and looks for views that might possibly be trying to do something
        // clever with scrollers and then if it finds them changes to legacy scrollers. Quothe the
        // mailing list https://lists.apple.com/archives/cocoa-dev/2012/Mar/msg00939.html
        //  NSScrollView does various checks to see if the App is trying to put placards in the
        //  scroller area. If NSScrollView thinks there are placards, then it reverts back to legacy
        //  scrollers for compatibility. Some apps have been known to do this via a sibling view
        //  instead of a subview. This is why it intermittently happens during your animation as
        //  your sibling views momentarily overlap
        //
        // In addition to being a bad idea, it is poorly implemented and the scrollers randomly
        // have the wrong light/dark appearance, in addition to other visual glitches that words
        // can't describe.
        //
        // Well, I am trying to do something clever and I damn well want it to work. With a bit of
        // the old disassembler, I found this user default which seems to turn off the stupid.
        @"NSOverlayScrollersFallBackForAccessoryViews": @NO,

        // See https://github.com/ghostty-org/ghostty/pull/8625/files
        @"NSAutoFillHeuristicControllerEnabled": @NO,

        // Turn off “Add period with double-space”. NSTextInputContext reads the text before the
        // cursor and replaces a space with “. ” when you press space again. In vim the period
        // repeats the last command. Issue 13123.
        @"NSAutomaticPeriodSubstitutionEnabled": @NO,

        // The text input system can see the text before the cursor, so it could apply these to
        // the terminal too. None of them belong there. Text replacement stays on because it's
        // useful in text views, and the terminal implements it separately.
        @"NSAutomaticSpellingCorrectionEnabled": @NO,
        @"NSAutomaticCapitalizationEnabled": @NO,
        @"NSAutomaticQuoteSubstitutionEnabled": @NO,
        @"NSAutomaticDashSubstitutionEnabled": @NO,

        // On macOS 26 AppKit donates every distinct window and tab title to CoreSpotlight, which
        // runs each one through on-device text embedding. Terminal titles change constantly (job
        // names, session status), so this burns a lot of CPU in mediaanalysisd and
        // spotlightknowledged. AppKit reads this once at launch. Issue 13066.
        @"NSEnableWindowTabIndexing": @NO,
    };
}

+ (NSURL *)gitlabURLOnPasteboard {
    NSString *pasteboardString = [NSString stringFromPasteboard];
    NSString *const numbers = @"^[0-9a-f]{32}$";
    NSArray<NSString *> *regexen = @[
        @"^https://gitlab\\.com/gnachman/iterm2/uploads/[a-f0-9]*/com\\.googlecode\\.iterm2\\.plist$",
        @"^https://gitlab\\.com/-/project/[a-f0-9]*/uploads/[a-f0-9]*/com\\.googlecode\\.iterm2\\.plist$",
        numbers
    ];
    NSString *regex = [regexen it_objectPassingTest:^BOOL(NSString *regex, NSUInteger index, BOOL *stop) {
        return [pasteboardString isMatchedByRegex:regex];
    }];
    if (!regex) {
        return nil;
    }
    if ([regex isEqual:numbers]) {
        return [NSURL URLWithString:[NSString stringWithFormat:@"https://gitlab.com/-/project/252461/uploads/%@/com.googlecode.iterm2.plist", pasteboardString]];
    } else {
        return [NSURL URLWithString:pasteboardString];
    }
}

#if DEBUG
+ (void)handleGitlabURLOnPasteboard {
    NSURL *url = [self gitlabURLOnPasteboard];
    if (!url) {
        return;
    }
    NSUserDefaults *ud = [iTermUserDefaults userDefaults];
    NSString *urlString = url.absoluteString;
    if ([ud boolForKey:kPreferenceKeyLoadPrefsFromCustomFolder] &&
        [[ud stringForKey:kPreferenceKeyCustomFolder] isEqual:urlString]) {
        return;
    }
    const iTermWarningSelection selection =
    // Localization unneeded
    [iTermWarning showWarningWithTitle:@"Load settings from Gitlab settings-like URL on pasteboard?"
                               // Localization unneeded
                               actions:@[ @"OK", @"Cancel" ]
                             accessory:nil
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                               // Localization unneeded
                               heading:@"Load Gitlab Settings"
                                window:nil];
    if (selection == kiTermWarningSelection0) {
        [ud setBool:YES forKey:kPreferenceKeyLoadPrefsFromCustomFolder];
        [ud setObject:urlString forKey:kPreferenceKeyCustomFolder];
    }
}
#endif

+ (void)initializeUserDefaults {
#if DEBUG
    [self handleGitlabURLOnPasteboard];
#endif
    NSUserDefaults *userDefaults = [iTermUserDefaults userDefaults];
    [[self systemPreferenceOverrides] enumerateKeysAndObjectsUsingBlock:^(id  _Nonnull key, id  _Nonnull obj, BOOL * _Nonnull stop) {
        [userDefaults setObject:obj forKey:key];
    }];

    NSDictionary *infoDictionary = [[NSBundle bundleForClass:[self class]] infoDictionary];
    NSString *const thisVersion = infoDictionary[@"CFBundleVersion"];
    [self initializeAppVersionBeforeThisLaunch:thisVersion];
    [self initializeAllAppVersionsUsedOnThisMachine:thisVersion];

    // Load prefs from remote.
    [[iTermRemotePreferences sharedInstance] copyRemotePrefsToLocalUserDefaultsPreserving:self.systemPreferenceOverrides.allKeys];

    if ([iTermAdvancedSettingsModel enableCharacterAccentMenu]) {
        DLog(@"Accent menu enabled");
        [userDefaults setBool:YES forKey:@"ApplePressAndHoldEnabled"];
    }
}

#pragma mark - Default values

+ (NSDictionary *)defaultValueMap {
    static NSDictionary *dict;
    if (!dict) {
        dict = @{ kPreferenceKeyOpenBookmark: @NO,
                  kPreferenceKeyOpenArrangementAtStartup: @NO,
                  kPreferenceKeyAlwaysOpenWindowAtStartup: @NO,
                  kPreferenceKeyRestoreWindowsToSameSpaces: @YES,
                  kPreferenceKeyOpenNoWindowsAtStartup: @NO,
                  kPreferenceKeyQuitWhenAllWindowsClosed: @NO,
                  kPreferenceKeyConfirmClosingMultipleTabs: @YES,
                  kPreferenceKeyPromptOnQuit: @YES,
                  kPreferenceKeyPromptOnQuitEvenIfThereAreNoWindows: @NO,
                  kPreferenceKeyInstantReplayMemoryMegabytes: @4,
                  kPreferenceKeyAITimeout: @1200,
                  kPreferenceKeySavePasteAndCommandHistory: @NO,
                  kPreferenceKeyAddBonjourHostsToProfiles: @NO,
                  kPreferenceKeyNotifyOnlyForCriticalShellIntegrationUpdates: @YES,
                  kPreferenceKeyCheckForUpdatesAutomatically: @YES,
                  kPreferenceKeyCheckForTestReleases: @NO,
                  kPreferenceKeyLoadPrefsFromCustomFolder: @NO,
                  kPreferenceKeyUseCustomScriptsFolder: @NO,
                  kPreferenceKeyNeverRemindPrefsChangesLostForFileHaveSelection: @NO,
                  kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection: @0,
                  kPreferenceKeyCustomFolder: [NSNull null],
                  kPreferenceKeyCustomScriptsFolder: [NSNull null],
                  kPreferenceKeySelectionCopiesText: @YES,
                  kPreferenceKeyCopyLastNewline: @NO,
                  kPreferenceKeyAllowClipboardAccessFromTerminal: @NO,
                  kPreferenceKeyCharactersConsideredPartOfAWordForSelection: @"/-+\\~_.",
                  kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode: @(iTermSelectionWordModeCharacterList),
                  kPreferenceKeyWordSelectionRegexPattern: @"-|\\+|\\\\|~|_",
                  kPreferenceKeySmartWindowPlacement_Deprecated: @NO,
                  kPreferenceKeyUseAutoSaveFrames_Deprecated: @NO,
                  kPreferenceKeyWindowPlacement: @(iTermWindowPlacementPosition),
                  kPreferenceKeyAdjustWindowForFontSizeChange: @YES,
                  kPreferenceKeyMaximizeVerticallyOnly: @NO,
                  kPreferenceKeyLionStyleFullscreen: @YES,
                  kPreferenceKeySeparateWindowTitlePerTab: @YES,
                  kPreferenceKeyOpenTmuxWindowsIn: @(kOpenTmuxWindowsAsNativeWindows),
                  kPreferenceKeyTmuxDashboardLimit: @10,
                  kPreferenceKeyAutoHideTmuxClientSession: @NO,
                  kPreferenceKeyUseTmuxProfile: @YES,
                  kPreferenceKeyUseTmuxStatusBar: @YES,
                  kPreferenceKeyTmuxPauseModeAgeLimit: @120,
                  kPreferenceKeyTmuxUnpauseAutomatically: @NO,
                  kPreferenceKeyPhonyAllowSendingClipboardContents: @(iTermPasteboardReporterConfigurationAskEachTime),
                  kPreferenceKeyTmuxWarnBeforePausing: @YES,
                  kPreferenceKeyTmuxSyncClipboard: @NO,
                  kPreferenceKeyOpenTmuxWindowsAsTabsInAttachingWindow: @0,
                  kPreferenceKeyOpenUnrecognizedTmuxWindowsIn: @0,
                  kPreferenceKeyUseMetal: @YES,
                  kPreferenceKeyDisableMetalWhenUnplugged: @YES,
                  kPreferenceKeyDisableInLowPowerMode: @YES,
                  kPreferenceKeyPreferIntegratedGPU: @YES,
                  kPreferenceKeyMaximizeThroughput: @YES,
                  kPreferenceKeyMaximumConcurrentTokenExecutions: @0,
                  kPreferenceKeyMaximumConcurrentTokenExecutionsAutomatic: @YES,  // ignored - synthetic value
                  kPreferenceKeyEnableAPIServer: @NO,
                  kPreferenceKeyAPIAuthentication: @0,  // ignored — synthetic value
                  kPreferenceKeyEnableAI: @NO,  // ignored - synthetic value
                  kPreferenceKeyBidi: @YES,
                  kPreferenceKeySshIntegrationForURLs: @NO,
                  kPreferenceKeyOpenAIAPIKey: @"",
                  kPreferenceKeyAIAPIKey: @"",
                  kPreferenceKeyAIPrompt: iTermDefaultAIPrompt,
                  kPreferenceKeyAIPromptAIChat: iTermDefaultAIPromptAIChat,
                  kPreferenceKeyAIPromptAIChatReadOnlyTerminal: iTermDefaultAIPromptAIChatReadOnlyTerminal,
                  kPreferenceKeyAIPromptAIChatReadWriteTerminal: iTermDefaultAIPromptAIChatReadWriteTerminal,
                  kPreferenceKeyAIPromptAIChatBrowser: iTermDefaultAIPromptAIChatBrowser,
                  kPreferenceKeyAIPromptAIChatReadOnlyTerminalBrowser: iTermDefaultAIPromptAIChatReadOnlyTerminalBrowser,
                  kPreferenceKeyAIPromptAIChatReadWriteTerminalBrowser: iTermDefaultAIPromptAIChatReadWriteTerminalBrowser,
                  kPreferenceKeyAIPromptAIChatOrchestration: iTermDefaultAIPromptAIChatOrchestration,
                  kPreferenceKeyAIPromptCodeReview: iTermDefaultAIPromptCodeReview,
                  kPreferenceKeyAIPromptCodeReviewSystem: iTermBundledCodeReviewSystemPrompt(),
                  kPreferenceKeyAIPromptChatIcon: iTermDefaultAIPromptChatIcon,
                  kPreferenceKeyAIPromptClaudeCodeAgents: iTermDefaultAIPromptClaudeCodeAgents,
                  kPreferenceKeyAIPromptClaudeCodeBrowser: iTermDefaultAIPromptClaudeCodeBrowser,
                  kPreferenceKeyAIPromptPlaceholder: @"",
                  kPreferenceKeyAlertOnMarksInOffscreenSessions: @NO,
                  kPreferenceKeyAIModel: @"gpt-4o-mini",
                  kPreferenceKeyAITokenLimit: @128000,
                  kPreferenceKeyAIResponseTokenLimit: @8192,
                  kPreferenceKeyAITermURL: @"",
                  kPreferenceKeyAITermUseLegacyAPI: @NO,
                  kPreferenceKeyAITermAPI: @(iTermAIAPIResponses),
                  kPreferenceKeyIndicateNonDefaultValues: @NO,
                  kPreferenceKeyAICompletion: @NO,  // ignored - synthetic value
                  kPreferenceKeyAIFeatureHostedFileSearch: @NO,
                  kPreferenceKeyAIFeatureHostedCodeInterpreter: @NO,
                  kPreferenceKeyAIFeatureHostedWebSearch: @NO,
                  kPreferenceKeyAIFeatureFunctionCalling: @NO,
                  kPreferenceKeyAIFeatureStreamingResponses: @NO,
                  kPreferenceKeyAIManualModelConfigurations: @[],
                  kPreferenceKeyAIEconomyModelName: @"",
                  kPreferenceKeyAIOllamaRegularModel: @"",
                  kPreferenceKeyAIOllamaEconomyModel: @"",
                  kPreferenceKeyUseRecommendedAIModel: @YES,
                  kPreferenceKeyAIVectorStore: @0,
                  kPreferenceKeyAIVendor: @(iTermAIVendorOpenAI),
                  kPreferenceKeyAISafetyCheck: @NO,
                  kPreferenceKeyAICustomHeadersEnabled: @NO,
                  kPreferenceKeyAICustomHeaders: @[],
                  kPreferenceKeyAIZeroDataRetention: @NO,
                  kPreferenceKeyAIModelUpdatesEnabled: @NO,

                  kPreferenceKeyAIPermissionCheckTerminalState: @(iTermAIPermissionAsk),
                  kPreferenceKeyAIPermissionRunCommands: @(iTermAIPermissionAsk),
                  kPreferenceKeyAIPermissionViewHistory: @(iTermAIPermissionAsk),
                  kPreferenceKeyAIPermissionWriteToClipboard: @(iTermAIPermissionAsk),
                  kPreferenceKeyAIPermissionControlTerminal: @(iTermAIPermissionAsk),
                  kPreferenceKeyAIPermissionViewManpages: @(iTermAIPermissionAsk),
                  kPreferenceKeyAIPermissionWriteToFilesystem: @(iTermAIPermissionAsk),
                  kPreferenceKeyAIPermissionActInWebBrowser: @(iTermAIPermissionAsk),

                  kPreferenceKeyTabStyle_Deprecated: @(TAB_STYLE_LIGHT),
                  kPreferenceKeyTabStyle: @(TAB_STYLE_LIGHT),
                  
                  kPreferenceKeyTabPosition: @(TAB_POSITION_TOP),
                  kPreferenceKeyStatusBarPosition: @(iTermStatusBarPositionTop),
                  kPreferenceKeyTopBottomMargins: @2,
                  kPreferenceKeySideMargins: @5,
                  kPreferenceKeyHideTabBar: @YES,
                  kPreferenceKeyHideTabNumber: @NO,
                  kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges: @NO,
                  kPreferenceKeyPreserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges: @NO,
                  kPreferenceKeyHideTabCloseButton: @NO,  // Deprecated
                  kPreferenceKeyTabsHaveCloseButton: @YES,
                  kPreferenceKeyHideTabActivityIndicator: @NO,
                  kPreferenceKeyShowNewOutputIndicator: @YES,
                  kPreferenceKeyStretchTabsToFillBar: @YES,
                  kPreferenceKeyScrollableSideTabBar: @YES,

                  kPreferenceKeyShowPaneTitles: @YES,
                  kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane: @NO,
                  kPreferenceKeyPerPaneBackgroundImage: @YES,
                  kPreferenceKeyHideMenuBarInFullscreen:@YES,
                  kPreferenceKeyUIElement: @NO,
                  kPreferenceKeyUIElementRequiresHotkeys: @NO,
                  kPreferenceKeyShowMenuBarItem: @NO,
                  kPreferenceKeyMenuBarItemString: @"",
                  kPreferenceKeyFlashTabBarInFullscreen:@NO,
                  kPreferenceKeyShowWindowNumber: @YES,
                  kPreferenceKeyShowJobName_Deprecated: @YES,
                  kPreferenceKeyShowProfileName_Deprecated: @NO,
                  kPreferenceKeyDimOnlyText: @NO,
                  kPreferenceKeyDimmingAmount: @0.4,
                  kPreferenceKeyDimInactiveSplitPanes: @YES,
                  kPreferenceKeyShowWindowBorder: @NO,
                  kPreferenceKeyHideScrollbar: @NO,
                  kPreferenceKeyDisableFullscreenTransparencyByDefault: @NO,
                  kPreferenceKeyEnableDivisionView: @YES,
                  kPreferenceKeyEnableProxyIcon: @NO,
                  kPreferenceKeyDimBackgroundWindows: @NO,
                  kPreferenceKeySeparateStatusBarsPerPane: @NO,

                  kPreferenceKeyControlRemapping_Deprecated: @(kPreferencesModifierTagLegacyRightControl),
                  kPreferenceKeyLeftControlRemapping: @(kPreferencesModifierTagLeftControl),
                  kPreferenceKeyRightControlRemapping: @(kPreferencesModifierTagRightControl),
                  kPreferenceKeyKeyboardLocale: [NSNull null],

                  kPreferenceKeyLeftOptionRemapping: @(kPreferencesModifierTagLeftOption),
                  kPreferenceKeyRightOptionRemapping: @(kPreferencesModifierTagRightOption),
                  kPreferenceKeyLeftCommandRemapping: @(kPreferencesModifierTagLeftCommand),
                  kPreferenceKeyRightCommandRemapping: @(kPreferencesModifierTagRightCommand),
                  kPreferenceKeyFunctionRemapping: @(kPreferenceModifierTagFunction),
                  kPreferenceKeySwitchPaneModifier: @(kPreferenceModifierTagNone),
                  kPreferenceKeySwitchTabModifier: @(kPreferencesModifierTagEitherCommand),
                  kPreferenceKeySwitchWindowModifier: @(kPreferencesModifierTagCommandAndOption),
                  kPreferenceKeyEmulateUSKeyboard: @NO,
                  kPreferenceKeyHotkeyEnabled: @NO,
                  kPreferenceKeyRemapModifiersGlobally: @YES,
                  kPreferenceKeyForceKeyboard: @NO,
                  kPreferenceKeyForceKeyboardOncePerSession: @NO,
                  kPreferenceKeyAllowSymbolicHotKeys: @YES,
                  kPreferenceKeyHotKeyCode: @0,
                  kPreferenceKeyHotkeyCharacter: @0,
                  kPreferenceKeyHotkeyModifiers: @0,
                  kPreferenceKeyOpenQuicklyHotKeyCode: @0,
                  kPreferenceKeyOpenQuicklyHotkeyCharacter: @0,
                  kPreferenceKeyOpenQuicklyHotkeyModifiers: @0,
                  kPreferenceKeyHotKeyTogglesWindow_Deprecated: @NO,
                  kPreferenceKeyHotkeyProfileGuid_Deprecated: [NSNull null],
                  kPreferenceKeyHotkeyAutoHides_Deprecated: @YES,
                  kPreferenceKeyEnableHapticFeedbackForEsc: @NO,
                  kPreferenceKeyEnableSoundForEsc: @NO,
                  kPreferenceKeyVisualIndicatorForEsc: @NO,
                  kPreferenceKeyLanguageAgnosticKeyBindings: @NO,

                  kPreferenceKeyCmdClickOpensURLs: @YES,
                  kPreferenceKeyQuickLookUsesBrowserEngine: @NO,
                  kPreferenceKeyQuickLookHoverMode: @0,
                  kPreferenceKeyQuickLookHoverDelay: @0.75,
                  kPreferenceKeyQuickLookHoverAutoCloseDelay: @1.5,
                  kPreferenceKeyQuickLookHoverDomainAllowlist: @[],
                  kPreferenceKeyQuickLookHoverIncludesPlainTextURLs: @NO,
                  kPreferenceKeyControlLeftClickBypassesContextMenu: @NO,
                  kPreferenceKeyRightClickClickBypassesContextMenu: @NO,
                  kPreferenceKeyOptionClickMovesCursor: @YES,
                  kPreferenceKeyThreeFingerEmulatesMiddle: @NO,
                  kPreferenceKeyFocusFollowsMouse: @NO,
                  kPreferenceKeyFocusFollowsMouseIncludingSubviews: @NO,
                  kPreferenceKeyFocusOnRightOrMiddleClick: @NO,
                  kPreferenceKeyReportHorizontalScrollEvents: @YES,
                  kPreferenceKeyTripleClickSelectsFullWrappedLines: @YES,
                  kPreferenceKeyDoubleClickPerformsSmartSelection: @NO,
                  kPreferenceKeyEnterCopyModeAutomatically: @YES,
                  kPreferenceKeyClickToSelectCommand: @YES,
                  kPreferenceKeyWrapDroppedFilenamesInQuotesWhenPasting: @NO,

                  kPreferenceAutoCommandHistory: @NO,
                  kPreferenceAutoComposer: @NO,
                  
                  kPreferenceKeyPasteSpecialChunkSize: @1024,
                  kPreferenceKeyPasteSpecialChunkDelay: @0.01,
                  kPreferenceKeyPasteSpecialSpacesPerTab: @4,
                  kPreferenceKeyPasteSpecialTabTransform: @0,
                  kPreferenceKeyPasteSpecialEscapeShellCharsWithBackslash: @NO,
                  kPreferenceKeyPasteSpecialConvertUnicodePunctuation: @NO,
                  kPreferenceKeyPasteSpecialConvertDosNewlines: @YES,
                  kPreferenceKeyPasteSpecialRemoveControlCodes: @YES,
                  kPreferenceKeyPasteSpecialBracketedPasteMode: @YES,
                  kPreferencesKeyPasteSpecialUseRegexSubstitution: @NO,
                  kPreferencesKeyPasteSpecialRegex: @"",
                  kPreferencesKeyPasteSpecialSubstitution: @"",

                  kPreferenceKeyPasteWarningNumberOfSpacesPerTab: @4,
                  kPreferenceKeyShowFullscreenTabBar: @YES,
                  kPreferenceKeyNewTabsOpenAtEndOfTabBar: @YES,
                  kPreferenceKeyHotkeyMigratedFromSingleToMulti: @NO,
                  kPreferenceKeyMigratedDynamicProfileTagToFlag: @NO,
                  kPreferenceKeyLeftTabBarWidth: @150,
                  kPreferenceKeyDefaultToolbeltWidth: @250,
                  kPreferenceKeySizeChangesAffectProfile: @NO,
                  kPreferenceKeyHTMLTabTitles: @NO,
                  kPreferenceKeyShowTabSwitcherWhenCyclingTabs: @NO,

                  kPreferenceKeyDisableTransparencyForKeyWindow: @NO,
                  kPreferenceKeyNeverBlockSystemShutdown: @NO,

                  kPreferenceKeyMenuActionImages: @YES,
              };
    }
    return dict;
}

+ (id)defaultObjectForKey:(NSString *)key {
    id obj = [self defaultValueMap][key];
    if ([obj isKindOfClass:[NSNull class]]) {
        return nil;
    } else {
        return obj;
    }
}

+ (BOOL)valueIsExplicitlySetForKey:(NSString *)key {
    id object = [[iTermUserDefaults userDefaults] objectForKey:key];
    return object != nil;
}

+ (BOOL)defaultValueForKey:(NSString *)key isCompatibleWithType:(PreferenceInfoType)type {
    id defaultValue = [self defaultValueMap][key];
    switch (type) {
        case kPreferenceInfoTypeIntegerTextField:
        case kPreferenceInfoTypeDoubleTextField:
        case kPreferenceInfoTypePopup:
            return ([defaultValue isKindOfClass:[NSNumber class]] &&
                    [defaultValue doubleValue] == ceil([defaultValue doubleValue]));
        case kPreferenceInfoTypeSegmentedControl:
            return ([defaultValue isKindOfClass:[NSNumber class]] &&
                    [defaultValue doubleValue] == ceil([defaultValue doubleValue]));
        case kPreferenceInfoTypeUnsignedIntegerTextField:
        case kPreferenceInfoTypeUnsignedIntegerPopup:
            return ([defaultValue isKindOfClass:[NSNumber class]]);
        case kPreferenceInfoTypeCheckbox:
        case kPreferenceInfoTypeInvertedCheckbox:
            return ([defaultValue isKindOfClass:[NSNumber class]] &&
                    ([defaultValue intValue] == YES ||
                     [defaultValue intValue] == NO));
        case kPreferenceInfoTypeSlider:
            return [defaultValue isKindOfClass:[NSNumber class]];
        case kPreferenceInfoTypeTokenField:
            return ([defaultValue isKindOfClass:[NSArray class]] ||
                    [defaultValue isKindOfClass:[NSNull class]]);
        case kPreferenceInfoTypeStringPopup:
        case kPreferenceInfoTypeStringTextField:
        case kPreferenceInfoTypePasswordTextField:
            return ([defaultValue isKindOfClass:[NSString class]] ||
                    [defaultValue isKindOfClass:[NSNull class]]);
        case kPreferenceInfoTypeStringTextView:
            return [defaultValue isKindOfClass:[NSString class]];
        case kPreferenceInfoTypeMatrix:
            return [defaultValue isKindOfClass:[NSString class]];
        case kPreferenceInfoTypeRadioButton:
            return [defaultValue isKindOfClass:[NSNumber class]];
        case kPreferenceInfoTypeColorWell:
            return [defaultValue isKindOfClass:[NSDictionary class]];
    }

    return NO;
}

#pragma mark - Computed values

// Returns a dictionary from key to a ^id() block. The block will return an object value for the
// preference or nil if the normal path (of taking the NSUserDefaults value or +defaultObjectForKey)
// should be used.
+ (NSDictionary *)computedObjectDictionary {
    static NSDictionary *dict;
    if (!dict) {
        dict = @{ kPreferenceKeyOpenArrangementAtStartup: BLOCK(computedOpenArrangementAtStartup),
                  kPreferenceKeyCustomFolder: BLOCK(computedCustomFolder),
                  kPreferenceKeyCustomScriptsFolder: BLOCK(computedCustomScriptsFolder),
                  kPreferenceKeyCharactersConsideredPartOfAWordForSelection: BLOCK(computedWordChars),
                  kPreferenceKeyTabStyle: BLOCK(computedTabStyle),
                  kPreferenceKeyUseMetal: BLOCK(computedUseMetal),
                  kPreferenceKeyTabsHaveCloseButton: BLOCK(computedTabsHaveCloseButton),
                  kPreferenceKeyLeftControlRemapping: BLOCK(computedLeftControlRemapping),
                  kPreferenceKeyRightControlRemapping: BLOCK(computedRightControlRemapping),
                  kPreferenceKeyWindowPlacement: BLOCK(computedWindowPlacement),
                  kPreferenceKeyHideTabBar: BLOCK(computedHideTabBar),
                  };
    }
    return dict;
}

+ (id)computedObjectForKey:(NSString *)key {
    id (^block)(void) = [self computedObjectDictionary][key];
    if (block) {
        return block();
    } else {
        return nil;
    }
}

+ (NSString *)uncomputedObjectForKey:(NSString *)key {
    id object = [[iTermUserDefaults userDefaults] objectForKey:key];
    if (!object) {
        object = [self defaultObjectForKey:key];
    }
    return object;
}

+ (id)objectForKey:(NSString *)key {
    id object = [self computedObjectForKey:key];
    if (!object) {
        object = [self uncomputedObjectForKey:key];
    }
    return object;
}

+ (void)setWithoutSideEffectsObject:(id)object forKey:(NSString *)key {
    if (object) {
        DLog(@"Set NSUserDefaults[%@] <- %@", key, object);
        [[iTermUserDefaults userDefaults] setObject:object forKey:key];
    } else {
        DLog(@"Delete %@ from NSUserDefaults", key);
        [[iTermUserDefaults userDefaults] removeObjectForKey:key];
    }
    // Keep any FastAccessors cache for this key coherent with the store
    // synchronously. This lives here (not only in setObject:forKey:) so that
    // every write path -- including setWithoutSideEffectsObject: callers like
    // the syntheticSetter pattern -- updates the cache immediately. The
    // KVO-backed update in iTermUserDefaultsObserver is delivered
    // asynchronously (deliberately, to avoid re-entrancy; see its comments), so
    // without this a synchronous redraw could read a value that lags one step
    // behind a live change (e.g. dragging the dimming slider). This only
    // re-reads a scalar and has no observer/notification side effects.
    iTermPreferencesRefreshFastCachesForKey(key);
}

+ (void)setObject:(id)object forKey:(NSString *)key {
    DLog(@"setObject:%@ forKey:%@", object, key);
    NSArray *observers = gObservers[key];
    id before = nil;
    if (observers) {
        before = [self objectForKey:key];

        // nil out observers if there is no change.
        if (before && object && [before isEqual:object]) {
            observers = nil;
        } else if (!before && !object) {
            observers = nil;
        }
    }
    // Writes the store and synchronously refreshes any FastAccessors cache for
    // this key (see that method), so the observers and notification below see
    // an up-to-date cache.
    [self setWithoutSideEffectsObject:object forKey:key];

    for (void (^block)(id, id) in observers) {
        block(before, object);
    }

    [[iTermPreferenceDidChangeNotification notificationWithKey:key value:object] post];
}

#pragma mark - APIs

+ (BOOL)keyHasDefaultValue:(NSString *)key {
    return ([self defaultValueMap][key] != nil);
}

+ (BOOL)boolForKey:(NSString *)key {
    return [[NSNumber coerceFrom:[self objectForKey:key]] boolValue];
}

+ (void)setBool:(BOOL)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}

+ (int)intForKey:(NSString *)key {
    return [[NSNumber coerceFrom:[self objectForKey:key]] intValue];
}

+ (void)setInt:(int)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}

+ (NSInteger)integerForKey:(NSString *)key {
    return [[NSNumber coerceFrom:[self objectForKey:key]] integerValue];
}

+ (void)setInteger:(NSInteger)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}

+ (NSUInteger)unsignedIntegerForKey:(NSString *)key {
    return [[NSNumber coerceFrom:[self objectForKey:key]] unsignedIntegerValue];
}

+ (void)setUnsignedInteger:(NSUInteger)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}

+ (double)floatForKey:(NSString *)key {
    return [[NSNumber coerceFrom:[self objectForKey:key]] doubleValue];
}

+ (void)setFloat:(double)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}

+ (double)doubleForKey:(NSString *)key {
    return [[NSNumber coerceFrom:[self objectForKey:key]] doubleValue];
}

+ (void)setDouble:(double)value forKey:(NSString *)key {
    [self setObject:@(value) forKey:key];
}

+ (NSString *)stringForKey:(NSString *)key {
    id object = [self objectForKey:key];
    return [NSString castFrom:object];
}

+ (void)setString:(NSString *)value forKey:(NSString *)key {
    [self setObject:value forKey:key];
}

+ (void)addObserverForKey:(NSString *)key block:(void (^)(id before, id after))block {
    if (!gObservers) {
        gObservers = [[NSMutableDictionary alloc] init];
    }
    NSMutableArray *observersForKey = gObservers[key];
    if (!observersForKey) {
        observersForKey = [NSMutableArray array];
        gObservers[key] = observersForKey;
    }
    [observersForKey addObject:[block copy]];
}

+ (NSUInteger)maskForModifierTag:(iTermPreferencesModifierTag)tag {
    switch (tag) {
        case kPreferencesModifierTagLegacyRightControl:
            return NSEventModifierFlagControl;

        case kPreferencesModifierTagEitherCommand:
            return NSEventModifierFlagCommand;

        case kPreferencesModifierTagCommandAndOption:
            return NSEventModifierFlagCommand | NSEventModifierFlagOption;

        case kPreferencesModifierTagEitherOption:
            return NSEventModifierFlagOption;

        case kPreferenceModifierTagNone:
            return NSUIntegerMax;

        case kPreferenceModifierTagFunction:
            return NSEventModifierFlagFunction;

        default:
            NSLog(@"Unexpected value for maskForModifierTag: %d", tag);
            return NSEventModifierFlagCommand | NSEventModifierFlagOption;
    }
}

#pragma mark - Value Computation Methods

+ (NSNumber *)computedOpenArrangementAtStartup {
    if ([WindowArrangements count] == 0) {
        return @NO;
    } else {
        return nil;
    }
}

// Text fields don't like nil strings.
+ (NSString *)computedCustomFolder {
    NSString *prefsCustomFolder = [self uncomputedObjectForKey:kPreferenceKeyCustomFolder];
    return prefsCustomFolder ?: @"";
}

+ (NSString *)computedCustomScriptsFolder {
    NSString *folder = [self uncomputedObjectForKey:kPreferenceKeyCustomScriptsFolder];
    return folder ?: @"";
}

// Text fields don't like nil strings.
+ (NSString *)computedWordChars {
    NSString *wordChars =
        [self uncomputedObjectForKey:kPreferenceKeyCharactersConsideredPartOfAWordForSelection];
    return wordChars ?: @"";
}

// Migrates all pre-10.14 users now on 10.14 to automatic, since anything else looks bad.
+ (NSNumber *)computedTabStyle {
    NSNumber *value;
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyTabStyle];
    if (value) {
        return value;
    }
    // New value is not set yet. This migrates all users to automatic.
    return @(TAB_STYLE_AUTOMATIC);
}

+ (NSNumber *)computedLeftControlRemapping {
    NSNumber *value;
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyLeftControlRemapping];
    if (value) {
        return value;
    }
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyControlRemapping_Deprecated];
    if (value) {
        return @(value.intValue);
    }
    return [self defaultObjectForKey:kPreferenceKeyLeftControlRemapping];
}

+ (NSNumber *)computedWindowPlacement {
    NSNumber *value;
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyWindowPlacement];
    if (value) {
        return value;
    }
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeySmartWindowPlacement_Deprecated];
    if (value.boolValue) {
        return @(iTermWindowPlacementSmart);
    }
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyUseAutoSaveFrames_Deprecated];
    if (value.boolValue) {
        return @(iTermWindowPlacementSizeAndPosition);
    }
    return [self defaultObjectForKey:kPreferenceKeyWindowPlacement];
}

+ (NSNumber *)computedRightControlRemapping {
    NSNumber *value;
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyRightControlRemapping];
    if (value) {
        return value;
    }
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyControlRemapping_Deprecated];
    if (value) {
        return @(value.intValue);
    }
    return [self defaultObjectForKey:kPreferenceKeyRightControlRemapping];
}
+ (NSNumber *)computedTabsHaveCloseButton {
    NSNumber *value;
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyTabsHaveCloseButton];
    if (value) {
        return value;
    }

    value = [[iTermUserDefaults userDefaults] objectForKey:@"eliminateCloseButtons"];
    if (value) {
        return @(!value.boolValue);
    }

    return [self defaultObjectForKey:kPreferenceKeyTabsHaveCloseButton];
}

+ (NSNumber *)computedUseMetal {
    NSNumber *value;
    value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyUseMetal];
    if (value) {
        return value;
    }

    return @YES;
}

static BOOL gHideTabBarSuppressedDuringDrag = NO;

+ (BOOL)hideTabBarSuppressedDuringDrag {
    return gHideTabBarSuppressedDuringDrag;
}

+ (void)setHideTabBarSuppressedDuringDrag:(BOOL)suppressed {
    if (gHideTabBarSuppressedDuringDrag == suppressed) {
        return;
    }
    const BOOL hideTabBarBefore = [[self computedHideTabBar] boolValue];
    gHideTabBarSuppressedDuringDrag = suppressed;
    if ([[self computedHideTabBar] boolValue] == hideTabBarBefore) {
        // The user already shows the tab bar for single-tab windows, so
        // nothing visible changes. Skip the refresh: it refits every window
        // and session, which makes drags stutter with many windows (issue
        // 13187).
        return;
    }
    // Mirror what the Settings UI does when the user toggles "Hide tab bar
    // when only one tab is open": post kRefreshTerminalNotification so every
    // PseudoTerminal runs refreshTerminal: and refits its window.
    [[NSNotificationCenter defaultCenter] postNotificationName:kRefreshTerminalNotification
                                                        object:nil];
}

+ (NSNumber *)computedHideTabBar {
    if (gHideTabBarSuppressedDuringDrag) {
        return @NO;
    }
    NSNumber *value = [[iTermUserDefaults userDefaults] objectForKey:kPreferenceKeyHideTabBar];
    if (value) {
        return value;
    }
    return [self defaultObjectForKey:kPreferenceKeyHideTabBar];
}

+ (iTermUserDefaultsObserver *)sharedObserver {
    static iTermUserDefaultsObserver *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[iTermUserDefaultsObserver alloc] init];
    });
    return instance;
}

+ (NSString *)warningIdentifierForNeverWarnAboutShortLivedSessions:(NSString *)guid {
    return [NSString stringWithFormat:@"NeverWarnAboutShortLivedSessions_%@", guid];
}

@end

// `value` is _Atomic because readers on any thread load it without a lock while
// a refresh stores it (see iTermPreferencesFastCacheLock()). Both sides use
// memory_order_relaxed: only the value itself is shared, so no ordering with
// other memory is needed, and a relaxed load or store of a lock-free scalar is
// the same single plain instruction as before on arm64 and x86_64. `key` and
// `onceToken` are written before any read through the dispatch_once, so they
// stay plain.
typedef struct {
    NSString *key;
    _Atomic(BOOL) value;
    dispatch_once_t onceToken;
} iTermPreferencesBoolCache;

typedef struct {
    NSString *key;
    _Atomic(int) value;
    dispatch_once_t onceToken;
} iTermPreferencesIntCache;

typedef struct {
    NSString *key;
    _Atomic(double) value;
    dispatch_once_t onceToken;
} iTermPreferencesDoubleCache;

// A type that is not lock-free would make every atomic access call into a
// lock, which these accessors exist to avoid.
_Static_assert(__atomic_always_lock_free(sizeof(BOOL), 0), "_Atomic(BOOL) must be lock-free");
_Static_assert(__atomic_always_lock_free(sizeof(int), 0), "_Atomic(int) must be lock-free");
_Static_assert(__atomic_always_lock_free(sizeof(double), 0), "_Atomic(double) must be lock-free");

#define FAST_BOOL_ACCESSOR(accessorName, userDefaultsKey) \
+ (BOOL)accessorName { \
    static iTermPreferencesBoolCache cache = { \
        .key = userDefaultsKey, \
        .value = NO, \
        .onceToken = 0 \
    }; \
    return [self boolWithCache:&cache]; \
}

#define FAST_INT_ACCESSOR(accessorName, userDefaultsKey) \
+ (int)accessorName { \
    static iTermPreferencesIntCache cache = { \
        .key = userDefaultsKey, \
        .value = 0, \
        .onceToken = 0 \
    }; \
    return [self intWithCache:&cache]; \
}

#define FAST_DOUBLE_ACCESSOR(accessorName, userDefaultsKey) \
+ (double)accessorName { \
    static iTermPreferencesDoubleCache cache = { \
        .key = userDefaultsKey, \
        .value = 0, \
        .onceToken = 0 \
    }; \
    return [self doubleWithCache:&cache]; \
}

// Serializes FastAccessors cache refreshes so a cache never ends up holding a
// value staler than the persisted one. A refresh RE-READS the current resolved
// value (rather than storing the value we wrote), so the cache is a read-through
// mirror of whatever cfprefsd currently resolves the key to; cross-process
// last-writer-wins conflicts are resolved by CFPreferences, not here. But two
// refreshes for the same key can run concurrently (a synchronous in-process
// write on one thread vs. the async KVO refresh on main). Without serialization
// a refresh that read an older value could assign it after one that read the
// newer value -- a lost update. Holding this lock across the read AND the assign
// makes the last refresher to acquire it read NSUserDefaults at that instant and
// win, so the cache converges to the current value regardless of thread order.
// Readers of cache->value do not take the lock: they do a relaxed atomic load,
// which can see a value a moment old but never a torn or undefined one. Only the
// refreshers serialize against each other, and each stores the value with a
// relaxed atomic store while holding the lock.
static id iTermPreferencesFastCacheLock(void) {
    static id lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lock = [[NSObject alloc] init];
    });
    return lock;
}

// Maps a user defaults key to the block that refreshes the FastAccessors cache
// for that key. Exactly one block per key: every FAST_*_ACCESSOR has its own
// static cache struct with a unique key, installed once under dispatch_once.
// (The async twin, -[iTermUserDefaultsObserver observeKey:block:], also keeps
// only one block per key, so a single-block model is the real invariant.)
static NSMutableDictionary<NSString *, void (^)(void)> *sFastCacheRefreshBlocks;

static void iTermPreferencesRefreshFastCachesForKey(NSString *key) {
    void (^block)(void);
    @synchronized (ITNonnilLock(iTermPreferencesFastCacheLock())) {
        block = sFastCacheRefreshBlocks[key];
    }
    // The block re-acquires the lock around its own read+assign, so we don't
    // hold it across the call.
    if (block) {
        block();
    }
}

@implementation iTermPreferences (FastAccessors)

// Installs the synchronous registry entry and the async KVO observer for a fast
// accessor, then performs the initial read. Registration happens BEFORE the
// initial read on purpose: a write that lands during construction must not be
// missed. If we read first, a write in the gap would be seen by neither the
// (not-yet-registered) sync path nor the KVO observer (registered without
// NSKeyValueObservingOptionInitial, so it never reports a change that predates
// addObserver:), latching a stale value until the next write. With registration
// first, the final refresh() re-reads the current value under the lock, and any
// write after registration triggers the normal refresh paths.
+ (void)installFastCacheForKey:(NSString *)key refresh:(void (^)(void))refresh {
    // Fast accessors must not be used on computed keys. The refresh block reads
    // the pref while holding iTermPreferencesFastCacheLock(); if the getter for a
    // computed key read another fast accessor, that accessor's first-use
    // dispatch_once could need the same lock on another thread, forming a
    // dispatch_once <-> lock deadlock. All current fast-accessor keys are plain
    // (non-computed), and this assert keeps it that way.
    ITAssertWithMessage([self computedObjectDictionary][key] == nil,
                        @"Fast accessor installed on computed key %@", key);
    @synchronized (ITNonnilLock(iTermPreferencesFastCacheLock())) {
        if (!sFastCacheRefreshBlocks) {
            sFastCacheRefreshBlocks = [[NSMutableDictionary alloc] init];
        }
        sFastCacheRefreshBlocks[key] = [refresh copy];
    }
    [[self sharedObserver] observeKey:key block:refresh];
    refresh();
}

+ (BOOL)boolWithCache:(iTermPreferencesBoolCache *)cache {
    dispatch_once(&cache->onceToken, ^{
        [self installFastCacheForKey:cache->key refresh:^{
            @synchronized (ITNonnilLock(iTermPreferencesFastCacheLock())) {
                atomic_store_explicit(&cache->value, [self boolForKey:cache->key], memory_order_relaxed);
            }
        }];
    });
    return atomic_load_explicit(&cache->value, memory_order_relaxed);
}

+ (int)intWithCache:(iTermPreferencesIntCache *)cache {
    dispatch_once(&cache->onceToken, ^{
        [self installFastCacheForKey:cache->key refresh:^{
            @synchronized (ITNonnilLock(iTermPreferencesFastCacheLock())) {
                atomic_store_explicit(&cache->value, [self intForKey:cache->key], memory_order_relaxed);
            }
        }];
    });
    return atomic_load_explicit(&cache->value, memory_order_relaxed);
}

+ (double)doubleWithCache:(iTermPreferencesDoubleCache *)cache {
    dispatch_once(&cache->onceToken, ^{
        [self installFastCacheForKey:cache->key refresh:^{
            @synchronized (ITNonnilLock(iTermPreferencesFastCacheLock())) {
                atomic_store_explicit(&cache->value, [self doubleForKey:cache->key], memory_order_relaxed);
            }
        }];
    });
    return atomic_load_explicit(&cache->value, memory_order_relaxed);
}

// Only plain keys here: fast accessors must not be used on computed keys (see
// the deadlock note in +installFastCacheForKey:refresh:).
FAST_BOOL_ACCESSOR(hideTabActivityIndicator, kPreferenceKeyHideTabActivityIndicator)
FAST_BOOL_ACCESSOR(maximizeThroughput, kPreferenceKeyMaximizeThroughput)
FAST_BOOL_ACCESSOR(useTmuxProfile, kPreferenceKeyUseTmuxProfile)
FAST_BOOL_ACCESSOR(bidiEnabled, kPreferenceKeyBidi)
FAST_BOOL_ACCESSOR(allowClipboardAccessFromTerminal, kPreferenceKeyAllowClipboardAccessFromTerminal)
FAST_BOOL_ACCESSOR(dimOnlyText, kPreferenceKeyDimOnlyText)

FAST_INT_ACCESSOR(sideMargins, kPreferenceKeySideMargins)
FAST_INT_ACCESSOR(topBottomMargins, kPreferenceKeyTopBottomMargins)

FAST_BOOL_ACCESSOR(perPaneBackgroundImage, kPreferenceKeyPerPaneBackgroundImage)
FAST_DOUBLE_ACCESSOR(splitPaneDimmingAmount, kPreferenceKeyDimmingAmount)
FAST_BOOL_ACCESSOR(dimBackgroundWindows, kPreferenceKeyDimBackgroundWindows)

@end
