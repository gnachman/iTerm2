//
//  iTermPreferences.h
//  iTerm
//
//  Created by George Nachman on 4/6/14.
//
//

#import <Foundation/Foundation.h>
#import "PreferenceInfo.h"

extern NSString *const iTermMetalSettingsDidChangeNotification;
extern NSString *const iTermAutoComposerDidChangeNotification;

typedef NS_ENUM(NSUInteger, iTermAIPermission) {
    iTermAIPermissionAsk = 0,
    iTermAIPermissionAllow = 1,
    iTermAIPermissionNever = 2
};

// Values for kPreferenceKeyOpenTmuxWindowsIn (corresponds to tags in control).
typedef NS_ENUM(NSInteger, iTermOpenTmuxWindowsMode) {
    kOpenTmuxWindowsAsNativeWindows = 0,
    kOpenTmuxWindowsAsNativeTabsInNewWindow = 1,
    kOpenTmuxWindowsAsNativeTabsInExistingWindow = 2
};

// Values for kPreferenceKeyTabStyle. Do not alter values in this enumeration as they are saved in the preferences.
typedef NS_ENUM(int, iTermPreferencesTabStyle) {
    TAB_STYLE_LIGHT = 0,
    TAB_STYLE_DARK = 1,
    TAB_STYLE_LIGHT_HIGH_CONTRAST = 2,
    TAB_STYLE_DARK_HIGH_CONTRAST = 3,
    TAB_STYLE_AUTOMATIC = 4,  // automatic + normal windows. This has the side-effect of changing compact windows to normal.
    TAB_STYLE_MINIMAL = 5,  // minimal + compact windows. Changes normal windows to compact.
    TAB_STYLE_COMPACT = 6  // automatic + compact windows. This should be like automatic, except it has a side-effect of changing normal windows to compact.
};

typedef NS_ENUM(NSUInteger, iTermStatusBarPosition) {
    iTermStatusBarPositionTop,
    iTermStatusBarPositionBottom
};

// Values for kPreferenceKeyTabPosition (corresponds to tags in control).
#define TAB_POSITION_TOP PSMTab_TopTab
#define TAB_POSITION_BOTTOM PSMTab_BottomTab
#define TAB_POSITION_LEFT PSMTab_LeftTab
#define TAB_POSITION_RIGHT PSMTab_RightTab

// Values for kPreferenceKeyXxxRemapping (corresponds to tags in controls).
// Note that this serves two purposes. It describes what keys are remapped to and also the shortcuts
// for navigating to tab/window/pane by number.
typedef NS_ENUM(int, iTermPreferencesModifierTag) {
    // This was the old way of remapping right control and also continues to describe either control for the puporses of switching windows/tabs.
    kPreferencesModifierTagLegacyRightControl = 1,
    kPreferencesModifierTagLeftOption = 2,
    kPreferencesModifierTagRightOption = 3,
    kPreferencesModifierTagEitherCommand = 4,
    kPreferencesModifierTagEitherOption = 5,  // refers to any option key
    kPreferencesModifierTagCommandAndOption = 6,  // both cmd and opt at the same time
    kPreferencesModifierTagLeftCommand = 7,
    kPreferencesModifierTagRightCommand = 8,

    kPreferenceModifierTagNone = 9,  // No modifier assigned (not available for all popups)

    kPreferenceModifierTagFunction = 10,  // fn key, and no l/r distinction exists here

    // Modern way of remapping control.
    kPreferencesModifierTagLeftControl = 11,
    kPreferencesModifierTagRightControl = 12,

};

typedef NS_ENUM(NSInteger, iTermPreferenceSavePrefsMode) {
    iTermPreferenceSavePrefsModeOnQuit = 0,
    iTermPreferenceSavePrefsModeNever = 1,  // default
    iTermPreferenceSavePrefsModeAlways = 2
};

typedef NS_ENUM(NSUInteger, iTermAIAPI) {
    iTermAIAPICompletions = 0,
    iTermAIAPIChatCompletions = 1,
    iTermAIAPIResponses = 2,
    iTermAIAPIGemini = 3,
    iTermAIAPIEarlyO1 = 4,
    iTermAIAPILlama = 5,
    iTermAIAPIDeepSeek = 6,
    iTermAIAPIAnthropic = 7,
    iTermAIAPIAppleIntelligence = 8
};

typedef NS_ENUM(NSUInteger, iTermAIVendor) {
    iTermAIVendorDeepSeek = 0,
    iTermAIVendorGemini = 1,
    iTermAIVendorOpenAI = 2,
    iTermAIVendorLlama = 3,
    iTermAIVendorAnthropic = 4,
    iTermAIVendorApple = 5,
    // Append-only: prefs store this raw value.
    iTermAIVendorXAI NS_SWIFT_NAME(xAI) = 6
};

typedef NS_ENUM(NSUInteger, iTermAIPrompt) {
    iTermAIPromptEngageAI = 0,
    iTermAIPromptAIChat = 1,
    iTermAIPromptAIChatReadOnlyTerminal = 2,
    iTermAIPromptAIChatReadWriteTerminal = 3,
    iTermAIPromptAIChatBrowser = 4,
    iTermAIPromptAIChatReadOnlyTerminalBrowser = 5,
    iTermAIPromptAIChatReadWriteTerminalBrowser = 6,
    iTermAIPromptAIChatOrchestration = 7,
    iTermAIPromptCodeReviewSystem = 8,
    iTermAIPromptChatIcon = 9,
    iTermAIPromptClaudeCodeAgents = 10,
    iTermAIPromptClaudeCodeBrowser = 11,
};

// Whether `prompt` is only used by iTerm2’s own AI features, so editing it
// needs the AI plugin and generative AI to be allowed. The Claude Code
// integration’s prompts go to Claude Code, which needs neither.
BOOL iTermAIPromptRequiresGenerativeAI(iTermAIPrompt prompt);

typedef NS_ENUM(NSUInteger, iTermWindowPlacement) {
    iTermWindowPlacementSystem,
    iTermWindowPlacementSmart,
    iTermWindowPlacementSizeAndPosition,
    iTermWindowPlacementPosition,
};

typedef NS_ENUM(NSUInteger, iTermSelectionWordMode) {
    iTermSelectionWordModeCharacterList,
    iTermSelectionWordModeRegularExpression
};

// General
extern NSString *const kPreferenceKeyOpenBookmark;
extern NSString *const kPreferenceKeyOpenArrangementAtStartup;
extern NSString *const kPreferenceKeyAlwaysOpenWindowAtStartup;
extern NSString *const kPreferenceKeyRestoreWindowsToSameSpaces;
extern NSString *const kPreferenceKeyOpenNoWindowsAtStartup;
extern NSString *const kPreferenceKeyQuitWhenAllWindowsClosed;
extern NSString *const kPreferenceKeyConfirmClosingMultipleTabs;
extern NSString *const kPreferenceKeyPromptOnQuit;
extern NSString *const kPreferenceKeyPromptOnQuitEvenIfThereAreNoWindows;
extern NSString *const kPreferenceKeyInstantReplayMemoryMegabytes;
extern NSString *const kPreferenceKeyAITimeout;
extern NSString *const kPreferenceKeySavePasteAndCommandHistory;
extern NSString *const kPreferenceKeyAddBonjourHostsToProfiles;
extern NSString *const kPreferenceKeyNotifyOnlyForCriticalShellIntegrationUpdates;
extern NSString *const kPreferenceKeyCheckForUpdatesAutomatically;
extern NSString *const kPreferenceKeyCheckForTestReleases;
extern NSString *const kPreferenceKeyLoadPrefsFromCustomFolder;
extern NSString *const kPreferenceKeyUseCustomScriptsFolder;  // Bool
extern NSString *const kPreferenceKeyOpenAIAPIKey;  // deprecated
extern NSString *const kPreferenceKeyAIAPIKey;
extern NSString *const kPreferenceKeyAIPrompt;
extern NSString *const kPreferenceKeyAIPromptAIChat;
extern NSString *const kPreferenceKeyAIPromptAIChatReadOnlyTerminal;
extern NSString *const kPreferenceKeyAIPromptAIChatReadWriteTerminal;
extern NSString *const kPreferenceKeyAIPromptAIChatBrowser;
extern NSString *const kPreferenceKeyAIPromptAIChatReadOnlyTerminalBrowser;
extern NSString *const kPreferenceKeyAIPromptAIChatReadWriteTerminalBrowser;
extern NSString *const kPreferenceKeyAIPromptAIChatOrchestration;
extern NSString *const kPreferenceKeyAIPromptCodeReview;
extern NSString *const kPreferenceKeyAIPromptCodeReviewSystem;
extern NSString *const kPreferenceKeyAIPromptChatIcon;
// The shipped default for kPreferenceKeyAIPromptChatIcon. Exposed so
// tests can verify the template independent of the machine's defaults.
extern NSString *iTermDefaultAIPromptChatIcon;
extern NSString *const kPreferenceKeyAIPromptClaudeCodeAgents;
// The global agent and subagent prompt for the Claude Code integration. Empty
// by default: it is for the user’s own instructions.
extern NSString *iTermDefaultAIPromptClaudeCodeAgents;
extern NSString *const kPreferenceKeyAIPromptClaudeCodeBrowser;
// The shipped default for kPreferenceKeyAIPromptClaudeCodeBrowser, added for
// Claude Code running in a workgroup with a browser. iTerm2 replaces
// {{browserCommand}} with the command that shows a page in that browser.
extern NSString *iTermDefaultAIPromptClaudeCodeBrowser;
// Names of the variables (in the interpolated-string "ai" scope) that
// templated prompts must reference. Shared by the feature code that
// supplies the value and the Settings warning that checks the template
// references it, so the two cannot drift.
extern NSString *const iTermAIPromptVariablePrompt;   // Engage AI: the user's query
extern NSString *const iTermAIPromptVariableSubject;  // Chat List Icon: the chat's title
// In the Claude Code Browser Instructions prompt, replaced with the command that
// shows a page in the workgroup's browser. Shared with the Settings warning.
extern NSString *const iTermAIPromptClaudeCodeBrowserCommandPlaceholder;
extern NSString *const kPreferenceKeyAIPromptPlaceholder;  // not a real setting, just there to make the prefs UI infra happy
extern NSString *const kPreferenceKeyAIModel;
extern NSString *const kPreferenceKeyAITokenLimit;
extern NSString *const kPreferenceKeyAIResponseTokenLimit;

// Note: if kPreferenceKeyNeverRemindPrefsChangesLostForFileHaveSelection is false, then use the default value (.never).
// Otherwise, respect this value.
extern NSString *const kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection;  // iTermPreferenceSavePrefsMode
extern NSString *const kPreferenceKeyNeverRemindPrefsChangesLostForFileHaveSelection;
extern NSString *const kPreferenceKeyCustomFolder;  // Path/URL to location with prefs. Path may have ~ in it.
extern NSString *const kPreferenceKeyCustomScriptsFolder;  // Path to scripts folder
extern NSString *const kPreferenceKeySelectionCopiesText;
extern NSString *const kPreferenceKeyCopyLastNewline;
extern NSString *const kPreferenceKeyAllowClipboardAccessFromTerminal;
extern NSString *const kPreferenceKeyCharactersConsideredPartOfAWordForSelection;
extern NSString *const kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode;
extern NSString *const kPreferenceKeyWordSelectionRegexPattern;
extern NSString *const kPreferenceKeySmartWindowPlacement_Deprecated;
extern NSString *const kPreferenceKeyUseAutoSaveFrames_Deprecated;
extern NSString *const kPreferenceKeyWindowPlacement;
extern NSString *const kPreferenceKeyAdjustWindowForFontSizeChange;
extern NSString *const kPreferenceKeyMaximizeVerticallyOnly;
extern NSString *const kPreferenceKeyLionStyleFullscreen;
extern NSString *const kPreferenceKeySeparateWindowTitlePerTab;
extern NSString *const kPreferenceKeyOpenTmuxWindowsIn;
extern NSString *const kPreferenceKeyTmuxDashboardLimit;
extern NSString *const kPreferenceKeyAutoHideTmuxClientSession;
extern NSString *const kPreferenceKeyUseTmuxProfile;
extern NSString *const kPreferenceKeyUseTmuxStatusBar;
extern NSString *const kPreferenceKeyTmuxPauseModeAgeLimit;
extern NSString *const kPreferenceKeyTmuxUnpauseAutomatically;
extern NSString *const kPreferenceKeyTmuxWarnBeforePausing;
extern NSString *const kPreferenceKeyTmuxSyncClipboard;
extern NSString *const kPreferenceKeyUseMetal;
extern NSString *const kPreferenceKeyDisableMetalWhenUnplugged;
extern NSString *const kPreferenceKeyDisableInLowPowerMode;
extern NSString *const kPreferenceKeyPreferIntegratedGPU;
extern NSString *const kPreferenceKeyMaximizeThroughput;
// How many sessions may execute tokens at once (with task I/O monitors). 0 means automatic.
extern NSString *const kPreferenceKeyMaximumConcurrentTokenExecutions;
// Synthetic: whether kPreferenceKeyMaximumConcurrentTokenExecutions is 0 (automatic).
extern NSString *const kPreferenceKeyMaximumConcurrentTokenExecutionsAutomatic;
extern NSString *const kPreferenceKeyEnableAPIServer;
extern NSString *const kPreferenceKeyAPIAuthentication;
extern NSString *const kPreferenceKeyEnableAI;
extern NSString *const kPreferenceKeyBidi;
extern NSString *const kPreferenceKeySshIntegrationForURLs;

extern NSString *const kPhonyPreferenceKeyInstallAIPlugin;
extern NSString *const kPreferenceKeyPhonyAllowSendingClipboardContents;
extern NSString *const kPreferenceKeyAITermURL;
extern NSString *const kPreferenceKeyAITermUseLegacyAPI;  // deprecated
extern NSString *const kPreferenceKeyAITermAPI;  // NSNumber(iTermAIAPI)
extern NSString *const kPreferenceKeyIndicateNonDefaultValues;
extern NSString *const kPreferenceKeyAICompletion;
extern NSString *const kPreferenceKeyAIFeatureHostedCodeInterpreter;
extern NSString *const kPreferenceKeyAIFeatureHostedFileSearch;
extern NSString *const kPreferenceKeyAIFeatureHostedWebSearch;
extern NSString *const kPreferenceKeyAIFeatureFunctionCalling;
extern NSString *const kPreferenceKeyAIFeatureStreamingResponses;
extern NSString *const kPreferenceKeyAIVectorStore;
extern NSString *const kPreferenceKeyAIManualModelConfigurations;  // NSArray of NSDictionary
// Name of the manual model the user designated as the "economy" model: a
// cheaper model used for frequent, low-stakes background judgements (command
// safety, screen-idle detection). Empty string means none; the catalog's
// per-model economy pointer is then used instead. Resolved by
// LLMMetadata.economyModel(); consumed by ScreenWatchPoller and
// AISafetyClassifierBackend.
extern NSString *const kPreferenceKeyAIEconomyModelName;
extern NSString *const kPreferenceKeyUseRecommendedAIModel;
extern NSString *const kPreferenceKeyAIVendor;  // iTermAIVendor
// When the built-in Ollama vendor is the default, its models are discovered from
// the local server rather than a static catalog, so there is no sane automatic
// choice of which discovered tag to use. These hold the user's explicit picks.
// Empty string means "not chosen": the regular model then falls back to the
// lexicographically-first discovered tag, and the economy model falls back to
// the regular model. See LLMMetadata.recommendedModel(for:) and
// LLMMetadata.ollamaVendorEconomyModel().
extern NSString *const kPreferenceKeyAIOllamaRegularModel;
extern NSString *const kPreferenceKeyAIOllamaEconomyModel;
extern NSString *const kPreferenceKeyAISafetyCheck;  // boolean
extern NSString *const kPreferenceKeyAIModelUpdatesEnabled;  // boolean: periodically download the AI model catalog from iterm2.com

// Local (NoSync) flags that govern where the AI command-safety check runs.
// These form a privacy boundary (on-device vs. configured provider), so they
// are shared constants rather than scattered string literals: a typo fails to
// build instead of silently mis-routing. Read/written via
// [iTermUserDefaults userDefaults] (not the registered-defaults map) from both
// Swift and ObjC.
extern NSString *const kPreferenceKeyAISafetyCheckUsesAppleIntelligence;  // boolean: route the side-query on-device
extern NSString *const kPreferenceKeyAISafetyCheckProviderSwitchPending;  // boolean: still owe the user the switch prompt
extern NSString *const kPreferenceKeyAISafetyCheckProviderMigrationDone;  // boolean: one-time provider migration ran
extern NSString *const kPreferenceKeyAISafetyCheckNagComplete;  // boolean: opt-in nag already shown
extern NSString *const kPreferenceKeyAICustomHeadersEnabled;  // boolean
extern NSString *const kPreferenceKeyAICustomHeaders;  // NSArray of NSDictionary with "name"/"value" NSString entries
// boolean: the configured OpenAI org has Zero Data Retention enabled, so the
// Responses API must never send previous_response_id or rely on server-side
// stored state (store=false). Global because ZDR is an org-wide property, not
// something a user would want to configure per manually managed model.
extern NSString *const kPreferenceKeyAIZeroDataRetention;
extern NSString *const kPreferenceKeyOpenTmuxWindowsAsTabsInAttachingWindow;  // PHONY
extern NSString *const kPreferenceKeyOpenUnrecognizedTmuxWindowsIn;  // PHONY

extern NSString *const kPreferenceKeyAIPermissionCheckTerminalState;
extern NSString *const kPreferenceKeyAIPermissionRunCommands;
extern NSString *const kPreferenceKeyAIPermissionViewHistory;
extern NSString *const kPreferenceKeyAIPermissionWriteToClipboard;
extern NSString *const kPreferenceKeyAIPermissionControlTerminal;
extern NSString *const kPreferenceKeyAIPermissionViewManpages;
extern NSString *const kPreferenceKeyAIPermissionWriteToFilesystem;
extern NSString *const kPreferenceKeyAIPermissionActInWebBrowser;

// Appearance
extern NSString *const kPreferenceKeyTabStyle_Deprecated;
extern NSString *const kPreferenceKeyTabStyle;
extern NSString *const kPreferenceKeyTabPosition;
extern NSString *const kPreferenceKeyStatusBarPosition;
extern NSString *const kPreferenceKeyHideTabBar;
extern NSString *const kPreferenceKeyHideTabNumber;
extern NSString *const kPreferenceKeyPreserveWindowSizeWhenTabBarVisibilityChanges;
extern NSString *const kPreferenceKeyPreserveWindowSizeToKeepOnScreenWhenTabBarVisibilityChanges;
extern NSString *const kPreferenceKeyHideTabCloseButton;  // DEPRECATED
extern NSString *const kPreferenceKeyTabsHaveCloseButton;
extern NSString *const kPreferenceKeyHideTabActivityIndicator;
extern NSString *const kPreferenceKeyShowNewOutputIndicator;
extern NSString *const kPreferenceKeyShowPaneTitles;
extern NSString *const kPreferenceKeyShowPaneTitlesEvenIfOnlyOnePane;
extern NSString *const kPreferenceKeyPerPaneBackgroundImage;
extern NSString *const kPreferenceKeyHideMenuBarInFullscreen;
extern NSString *const kPreferenceKeyUIElement;
extern NSString *const kPreferenceKeyUIElementRequiresHotkeys;
extern NSString *const kPreferenceKeyShowMenuBarItem;
extern NSString *const kPreferenceKeyMenuBarItemString;
extern NSString *const kPreferenceKeyFlashTabBarInFullscreen;
extern NSString *const kPreferenceKeyStretchTabsToFillBar;
extern NSString *const kPreferenceKeyScrollableSideTabBar;
extern NSString *const kPreferenceKeyShowWindowNumber;
extern NSString *const kPreferenceKeyShowJobName_Deprecated;  // DEPRECATED
extern NSString *const kPreferenceKeyShowProfileName_Deprecated;  // DEPRECATED
extern NSString *const kPreferenceKeyDimOnlyText;
extern NSString *const kPreferenceKeyDimmingAmount;
extern NSString *const kPreferenceKeyDimInactiveSplitPanes;
extern NSString *const kPreferenceKeyShowWindowBorder;
extern NSString *const kPreferenceKeyHideScrollbar;
extern NSString *const kPreferenceKeyDisableFullscreenTransparencyByDefault;
extern NSString *const kPreferenceKeyEnableDivisionView;
extern NSString *const kPreferenceKeyEnableProxyIcon;
extern NSString *const kPreferenceKeyDimBackgroundWindows;
extern NSString *const kPreferenceKeySeparateStatusBarsPerPane;
extern NSString *const kPreferenceKeyHTMLTabTitles;
extern NSString *const kPreferenceKeyShowTabSwitcherWhenCyclingTabs;
extern NSString *const kPreferenceKeySideMargins;
extern NSString *const kPreferenceKeyTopBottomMargins;

// Keys
extern NSString *const kPreferenceKeyControlRemapping_Deprecated;  // Deprecated
extern NSString *const kPreferenceKeyLeftControlRemapping;
extern NSString *const kPreferenceKeyRightControlRemapping;
extern NSString *const kPreferenceKeyLeftOptionRemapping;
extern NSString *const kPreferenceKeyRightOptionRemapping;
extern NSString *const kPreferenceKeyLeftCommandRemapping;
extern NSString *const kPreferenceKeyRightCommandRemapping;
extern NSString *const kPreferenceKeyFunctionRemapping;
extern NSString *const kPreferenceKeySwitchPaneModifier;
extern NSString *const kPreferenceKeySwitchTabModifier;
extern NSString *const kPreferenceKeySwitchWindowModifier;
extern NSString *const kPreferenceKeyEmulateUSKeyboard;  // See issue 6994

extern NSString *const kPreferenceKeyHotkeyEnabled;
extern NSString *const kPreferenceKeyForceKeyboard;
extern NSString *const kPreferenceKeyForceKeyboardOncePerSession;
extern NSString *const kPreferenceKeyAllowSymbolicHotKeys;
extern NSString *const kPreferenceKeyKeyboardLocale;
extern NSString *const kPreferenceKeyHotKeyCode;
extern NSString *const kPreferenceKeyHotkeyCharacter;
extern NSString *const kPreferenceKeyHotkeyModifiers;
// Global hotkey that opens Open Quickly without activating iTerm2. All zero
// means unbound. No separate enabled-flag; an empty shortcut disables it.
extern NSString *const kPreferenceKeyOpenQuicklyHotKeyCode;
extern NSString *const kPreferenceKeyOpenQuicklyHotkeyCharacter;
extern NSString *const kPreferenceKeyOpenQuicklyHotkeyModifiers;
extern NSString *const kPreferenceKeyEnableHapticFeedbackForEsc;
extern NSString *const kPreferenceKeyEnableSoundForEsc;
extern NSString *const kPreferenceKeyVisualIndicatorForEsc;
extern NSString *const kPreferenceKeyRemapModifiersGlobally;

extern NSString *const kPreferenceKeyLanguageAgnosticKeyBindings;

// Migration to multi-hotkey window will move these settings into a profile.
extern NSString *const kPreferenceKeyHotKeyTogglesWindow_Deprecated;  // Deprecated
extern NSString *const kPreferenceKeyHotkeyProfileGuid_Deprecated;  // Deprecated
extern NSString *const kPreferenceKeyHotkeyAutoHides_Deprecated;  // Deprecated

// Pointer
extern NSString *const kPreferenceKeyCmdClickOpensURLs;
extern NSString *const kPreferenceKeyQuickLookUsesBrowserEngine;  // BOOL
extern NSString *const kPreferenceKeyQuickLookHoverMode;  // iTermQuickLookHoverMode (int)
extern NSString *const kPreferenceKeyQuickLookHoverDelay;  // double, seconds
extern NSString *const kPreferenceKeyQuickLookHoverAutoCloseDelay;  // double, seconds
extern NSString *const kPreferenceKeyQuickLookHoverDomainAllowlist;  // array of strings, one domain each
extern NSString *const kPreferenceKeyQuickLookHoverIncludesPlainTextURLs;  // BOOL: hover also previews URLs that aren't OSC 8 hyperlinks
extern NSString *const kPreferenceKeyControlLeftClickBypassesContextMenu;
extern NSString *const kPreferenceKeyRightClickClickBypassesContextMenu;
extern NSString *const kPreferenceKeyOptionClickMovesCursor;
extern NSString *const kPreferenceKeyThreeFingerEmulatesMiddle;
extern NSString *const kPreferenceKeyFocusFollowsMouse;
// Focus follows mouse also moves focus between the terminal and views in a pane, like the find bar.
extern NSString *const kPreferenceKeyFocusFollowsMouseIncludingSubviews;
extern NSString *const kPreferenceKeyTripleClickSelectsFullWrappedLines;
extern NSString *const kPreferenceKeyDoubleClickPerformsSmartSelection;
extern NSString *const kPreferenceKeyEnterCopyModeAutomatically;
extern NSString *const kPreferenceKeyClickToSelectCommand;
extern NSString *const kPreferenceKeyWrapDroppedFilenamesInQuotesWhenPasting;
extern NSString *const kPreferenceKeyFocusOnRightOrMiddleClick;
extern NSString *const kPreferenceKeyReportHorizontalScrollEvents;

// Not in prefs
// Stores the last CFBundleVersion run.
extern NSString *const kPreferenceKeyAppVersion;
extern NSString *const kPreferenceKeyAllAppVersions;
extern NSString *const kPreferenceKeySavedWindowPositions;

// Auto-command history (set through menu)
extern NSString *const kPreferenceAutoCommandHistory;
extern NSString *const kPreferenceAutoComposer;

extern NSString *const kPreferenceKeyPasteSpecialChunkSize;
extern NSString *const kPreferenceKeyPasteSpecialChunkDelay;
extern NSString *const kPreferenceKeyPasteSpecialSpacesPerTab;
extern NSString *const kPreferenceKeyPasteSpecialTabTransform;
extern NSString *const kPreferenceKeyPasteSpecialEscapeShellCharsWithBackslash;
extern NSString *const kPreferenceKeyPasteSpecialConvertUnicodePunctuation;
extern NSString *const kPreferenceKeyPasteSpecialConvertDosNewlines;
extern NSString *const kPreferenceKeyPasteSpecialRemoveControlCodes;
extern NSString *const kPreferenceKeyPasteSpecialBracketedPasteMode;
extern NSString *const kPreferencesKeyPasteSpecialUseRegexSubstitution;
extern NSString *const kPreferencesKeyPasteSpecialRegex;
extern NSString *const kPreferencesKeyPasteSpecialSubstitution;
extern NSString *const kPreferenceKeyLeftTabBarWidth;

extern NSString *const kPreferenceKeyPasteWarningNumberOfSpacesPerTab;

extern NSString *const kPreferenceKeyShowFullscreenTabBar;
extern NSString *const kPreferenceKeyNewTabsOpenAtEndOfTabBar;
extern NSString *const kPreferenceKeyDefaultToolbeltWidth;
extern NSString *const kPreferenceKeySizeChangesAffectProfile;
extern NSString *const kPreferenceKeyAlertOnMarksInOffscreenSessions;

// Set to YES on the first launch of a version that supports multiple hotkey windows.
extern NSString *const kPreferenceKeyHotkeyMigratedFromSingleToMulti;

// Set to YES after migrating dynamic profiles from the legacy "Dynamic" tag to the
// KEY_DYNAMIC_PROFILE boolean flag.
extern NSString *const kPreferenceKeyMigratedDynamicProfileTagToFlag;

// See iTermActionsModel. NOTE: This cannot be accessed with the usual getters and setters because
// it is array-valued.
extern NSString *const kPreferenceKeyActions;
// See iTermSnippetsModel. NOTE: This cannot be accessed with the usual getters and setters because
// it is array-valued.
extern NSString *const kPreferenceKeySnippets;

extern NSString *const kPreferenceKeyDisableTransparencyForKeyWindow;
extern NSString *const kPreferenceKeyNeverBlockSystemShutdown;
extern NSString *const kPreferenceKeyMenuActionImages;

extern NSString *const iTermDefaultAIPrompt;

@interface iTermPreferences : NSObject

// This should be called early during startup to set user defaults keys that fix problematic Apple
// settings and update the last-used version number.
+ (void)initializeUserDefaults;

// Last app version launched, if any.
+ (NSString *)appVersionBeforeThisLaunch;
+ (NSSet<NSString *> *)allAppVersionsUsedOnThisMachine;

+ (void)setObject:(id)object forKey:(NSString *)key;
+ (NSObject *)objectForKey:(NSString *)key;

+ (void)setWithoutSideEffectsObject:(id)object forKey:(NSString *)key;

+ (BOOL)boolForKey:(NSString *)key;
+ (void)setBool:(BOOL)value forKey:(NSString *)key;

+ (int)intForKey:(NSString *)key;
+ (void)setInt:(int)value forKey:(NSString *)key;

+ (NSInteger)integerForKey:(NSString *)key;
+ (void)setInteger:(NSInteger)value forKey:(NSString *)key;

+ (NSUInteger)unsignedIntegerForKey:(NSString *)key;
+ (void)setUnsignedInteger:(NSUInteger)value forKey:(NSString *)key;

+ (double)floatForKey:(NSString *)key;
+ (void)setFloat:(double)value forKey:(NSString *)key;

+ (double)doubleForKey:(NSString *)key;
+ (void)setDouble:(double)value forKey:(NSString *)key;

+ (NSString *)stringForKey:(NSString *)key;
+ (void)setString:(NSString *)value forKey:(NSString *)key;

// This is used for ensuring that all controls have default values.
+ (BOOL)keyHasDefaultValue:(NSString *)key;
+ (BOOL)defaultValueForKey:(NSString *)key isCompatibleWithType:(PreferenceInfoType)type;
+ (id)defaultObjectForKey:(NSString *)key;
+ (BOOL)valueIsExplicitlySetForKey:(NSString *)key;

// When the value held by |key| changes, the block is invoked with the old an
// new values. Either may be nil, but they are guaranteed to be different by
// value equality with isEqual:.
+ (void)addObserverForKey:(NSString *)key block:(void (^)(id before, id after))block;

+ (NSUInteger)maskForModifierTag:(iTermPreferencesModifierTag)tag;

// While set, computed reads of kPreferenceKeyHideTabBar return @NO, so the
// tab bar appears as if the user had unchecked "Hide tab bar when only one
// tab is open." Used during a tab drag so that hidden tab bars become real
// drop targets (issue 12846). Setting this does not write to user defaults.
+ (BOOL)hideTabBarSuppressedDuringDrag;
+ (void)setHideTabBarSuppressedDuringDrag:(BOOL)suppressed;

+ (NSString *)warningIdentifierForNeverWarnAboutShortLivedSessions:(NSString *)guid;
#if DEBUG
+ (NSURL *)gitlabURLOnPasteboard;
#endif

@end

@interface iTermPreferences (FastAccessors)
+ (BOOL)hideTabActivityIndicator;
+ (BOOL)maximizeThroughput;
+ (BOOL)useTmuxProfile;
+ (BOOL)bidiEnabled;
+ (BOOL)allowClipboardAccessFromTerminal;
+ (BOOL)dimOnlyText;
+ (int)sideMargins;
+ (int)topBottomMargins;
+ (BOOL)perPaneBackgroundImage;
+ (double)splitPaneDimmingAmount;
+ (BOOL)dimBackgroundWindows;
@end
