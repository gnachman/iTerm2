//
//  iTermUserDefaults.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 4/16/19.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const kSelectionRespectsSoftBoundariesKey;
extern NSString *const iTermShowSessionStatusInTabSubtitleDidChange;

// Posted (synchronously, on the migrating thread) by +migrateKeys:inUserDefaults:block: when a
// one-time migration changed at least one of its keys. The object is the NSUserDefaults that was
// migrated. userInfo holds iTermUserDefaultsMigrationValuesBeforeKey and
// iTermUserDefaultsMigrationValuesAfterKey, each a dictionary mapping a changed key to its value
// before or after the migration; a key absent from one of them had no value at that time.
extern NSString *const iTermUserDefaultsDidMigrateKeysNotification;
extern NSString *const iTermUserDefaultsMigrationValuesBeforeKey;
extern NSString *const iTermUserDefaultsMigrationValuesAfterKey;

@interface iTermUserDefaults : NSObject

// Call this before any access to +userDefaults to use a custom suite instead of standardUserDefaults.
+ (void)setCustomSuiteName:(nullable NSString *)suiteName;

// Returns the custom suite name if one was set via setCustomSuiteName:, otherwise nil.
+ (nullable NSString *)customSuiteName;

// The name to use in place of the suite name for this instance's folders on disk (its
// Application Support folder, dot directory, and secure settings fallback) and for IT2_SUITE,
// which clients use to find those folders. Returns nil when no custom suite was set.
//
// Usually this is the suite name itself. But the main app's folders are named iTerm2 and
// iterm2, and the default macOS file system is case-insensitive, so a suite named iterm2 in any
// case (as a checkout at ~/git/iterm2 gets) would share them. A development build would then
// adopt the main app's session servers and use its sockets. Such a suite gets a distinct name.
+ (nullable NSString *)customSuiteDirectoryName;

// The pure form of customSuiteDirectoryName, for testing.
+ (nullable NSString *)directoryNameForSuiteName:(nullable NSString *)suiteName;

// Returns the custom suite if set, otherwise standardUserDefaults.
+ (NSUserDefaults *)userDefaults;

+ (void)performMigrations;

// Exposed for testing. performMigrations forwards to this with self.userDefaults.
+ (void)performMigrationsInUserDefaults:(NSUserDefaults *)userDefaults;

// Runs a one-time migration that may change `keys` in `userDefaults`, then posts
// iTermUserDefaultsDidMigrateKeysNotification describing any of those keys it changed. Migrations
// of synced settings must go through this so that a change they make on their own is not
// mistaken for a user edit that needs to be copied to a custom settings folder.
+ (void)migrateKeys:(NSArray<NSString *> *)keys
     inUserDefaults:(NSUserDefaults *)userDefaults
              block:(void (^ NS_NOESCAPE)(void))block;

@property (class, nonatomic, copy) NSArray<NSString *> *searchHistory;
@property (class, nonatomic) BOOL secureKeyboardEntry;
@property (class, nonatomic) BOOL enableAutomaticProfileSwitchingLogging;

typedef NS_ENUM(NSUInteger, iTermAppleWindowTabbingMode) {
    iTermAppleWindowTabbingModeAlways,
    iTermAppleWindowTabbingModeFullscreen,
    iTermAppleWindowTabbingModeManual
};

@property (class, nonatomic, readonly) iTermAppleWindowTabbingMode appleWindowTabbingMode;
@property (class, nonatomic) BOOL haveBeenWarnedAboutTabDockSetting;
@property (class, nonatomic) BOOL requireAuthenticationAfterScreenLocks;
@property (class, nonatomic) BOOL openTmuxDashboardIfHiddenWindows;
@property (class, nonatomic) BOOL claudeCodeWorkgroupUpsellSuppressed;
@property (class, nonatomic, readonly) NSString *claudeCodeWorkgroupUpsellSuppressedUserDefaultsKey;
@property (class, nonatomic) BOOL claudeCodeHooksInstalled;
@property (class, nonatomic) BOOL claudeCodeTriggersInstalled;
// Absolute path to the directory Claude Code's settings.json was last
// found in (resolved from $CLAUDE_CONFIG_DIR, defaulting to ~/.claude).
// Persisted so app-launch's synchronous, main-thread reconciliation of
// claudeCodeHooksInstalled — which must not spawn a shell to re-resolve
// $CLAUDE_CONFIG_DIR — has a better guess than ~/.claude to check across
// restarts. nil until the real (shell-spawning) resolution has run once.
@property (class, nonatomic, copy, nullable) NSString *claudeCodeConfigDirPath;
// Sticky flag: set to YES when the user successfully installs the
// cc-status hook, cleared only by the Uninstall menu flow. Distinct
// from claudeCodeHooksInstalled, which is reconciled against disk on
// every launch — this one preserves the "user once completed setup"
// signal so we can detect when something else (e.g. Claude Code
// rewriting ~/.claude/settings.json) silently strips our hook.
@property (class, nonatomic) BOOL claudeCodeIntegrationCompleted;
// Whether existing Claude Code integration users were offered browser navigation setup.
@property (class, nonatomic) BOOL claudeCodeBrowserNavigationOffered;

// Whether session status (from cc-status, OSC 21337, OSC 7501, the
// SetTabStatus trigger, or iterm2.set_status) appears on the tab at all: the
// status text woven into the tab’s subtitle, the tint on that subtitle text,
// and the colored dot drawn as the tab’s icon. Default YES preserves the
// existing behavior. Posted as iTermShowSessionStatusInTabSubtitleDidChange
// when toggled so tabs can refresh their labels and icons live.
@property (class, nonatomic) BOOL showSessionStatusInTabSubtitle;
@property (class, nonatomic) BOOL haveExplainedHowToAddTouchbarControls;

// Set to YES after the one-time alert that explains the ⌘⇧T shortcut now
// performs Undo Close (it formerly toggled Show Tabs in Full Screen, which has
// moved to ⌘⇧U). NoSync because it is migration state, not a synced setting.
@property (class, nonatomic) BOOL haveWarnedAboutUndoCloseShortcutChange;
@property (class, nonatomic) BOOL haveWarnedAboutUndoKeyChange;

// Set to YES after the one-time notice warning macOS 12 users that a future beta
// will require macOS 13 (Phase 0 of the uv Python-runtime migration). NoSync
// because it is local notice state, not a synced setting.
@property (class, nonatomic) BOOL haveShownMacOS13RequirementNotice;
@property (class, nonatomic) BOOL ignoreSystemWindowRestoration;
@property (class, nonatomic) NSUInteger globalSearchMode;
@property (class, nonatomic) BOOL addTriggerInstant;
@property (class, nonatomic) BOOL addTriggerUpdateProfile;
@property (class, nonatomic, copy, nullable) NSString *lastSystemPythonVersionRequirement;
@property (class, nonatomic) BOOL probeForPassword;
@property (class, nonatomic, copy, nullable) NSString *importPath;
@property (class, nonatomic) BOOL shouldSendReturnAfterPassword;
@property (class, nonatomic, copy, nullable) NSDictionary<NSString *, NSNumber *> *windowCornerRadiusCache;
@property (class, nonatomic, copy, nullable) NSData *workgroupsData;

// Latched once the one-time backfill of default keyboard shortcuts
// onto pre-existing workgroup .navigation / .reload toolbar items
// has run. Stored locally (NoSync prefix) so it doesn't push
// migration state through synced prefs.
@property (class, nonatomic) BOOL workgroupShortcutsBackfilled;

// Latched once the one-time migration that flips the Claude Code
// workgroup's Diff peer mode from .regular to .diff has run.
// NoSync for the same reason as workgroupShortcutsBackfilled.
@property (class, nonatomic) BOOL claudeCodeDiffModeBackfilled;

// Latched once the one-time migration that rewrites the Claude Code
// workgroup's Code Review command to read its system prompt from the
// user-editable temp file (codeReviewSystemPromptFile) instead of the
// bundled code-review-system-prompt.txt has run. NoSync for the same
// reason as workgroupShortcutsBackfilled.
@property (class, nonatomic) BOOL claudeCodeReviewSystemPromptCommandBackfilled;
@property (class, nonatomic) BOOL claudeCodeReviewSettingsCommandBackfilled;

// Latched once the one-time migration that adds the Auto-Send Clippings
// When Idle toolbar item to the Claude Code workgroup's Code Review peer
// has run. NoSync for the same reason as workgroupShortcutsBackfilled.
@property (class, nonatomic) BOOL claudeCodeAutoSendClippingsBackfilled;

// Latched once the one-time migration that adds the Auto-Request Review
// When Idle toolbar item to the Claude Code workgroup's main (root)
// session has run. NoSync for the same reason as workgroupShortcutsBackfilled.
@property (class, nonatomic) BOOL claudeCodeAutoRequestReviewBackfilled;

// Latched once the one-time migration that adds the Code Review Model
// toolbar item (and the matching command variable) to the Claude Code
// workgroup's Code Review peer has run. NoSync for the same reason as
// workgroupShortcutsBackfilled.
@property (class, nonatomic) BOOL claudeCodeReviewModelSelectorBackfilled;

// Set when the user chooses “Don’t Ask Again” on the offer to interpret key
// bindings by physical key (shown when a keystroke fails to match a binding but
// would match on the same physical key, e.g. after an input-method change).
// NoSync because it is a local dismissal, not a synced setting.
@property (class, nonatomic) BOOL suppressPhysicalKeyBindingSuggestion;

// Tri-state consent for the AI model catalog updater (AIModelCatalogUpdater) to
// periodically download a refreshed, signed model list from the network.
// Defaults to Unknown; we ask the user once (and only if AI is fully enabled)
// before the very first download, because contacting the network is a change to
// the privacy model. NoSync: a privacy decision that should not travel through
// synced prefs to other machines.
typedef NS_ENUM(NSInteger, iTermAIModelCatalogUpdateConsent) {
    iTermAIModelCatalogUpdateConsentUnknown = 0,
    iTermAIModelCatalogUpdateConsentGranted = 1,
    iTermAIModelCatalogUpdateConsentDenied = 2
};
@property (class, nonatomic) iTermAIModelCatalogUpdateConsent aiModelCatalogUpdateConsent;

// Tri-state consent for automatically including a session's terminal state +
// visible screen with every AI chat message (the "Provide ... Automatically"
// escalation of the View Contents / Check Terminal State permissions when set to
// Always). Defaults to Unknown; auto-send is suppressed until Granted, so a legacy
// "Always" grant (e.g. an old "View History = Always" carried across the rename)
// cannot silently start sending the screen without an explicit, informed choice.
// The per-chat "Send Automatically" confirmation also sets Granted, so an explicit
// per-chat opt-in is never asked again. NoSync: a privacy decision that should not
// travel through synced prefs to other machines.
typedef NS_ENUM(NSInteger, iTermAutoProvideConsent) {
    iTermAutoProvideConsentUnknown = 0,
    iTermAutoProvideConsentGranted = 1,
    iTermAutoProvideConsentDenied = 2
};
@property (class, nonatomic) iTermAutoProvideConsent autoProvideConsent;

// Returns whether the previous process exited cleanly. The value is latched on
// first access: the on-disk flag is read then immediately reset so that if this
// process crashes before +markShutdownAsClean is called, the next launch will
// correctly see the previous shutdown as unclean. Subsequent calls return the
// cached value from first access.
@property (class, nonatomic, readonly) BOOL lastShutdownWasClean;

// Call during clean application termination to record that this launch ended
// cleanly. Writes to disk and synchronizes.
+ (void)markShutdownAsClean;

@end

NS_ASSUME_NONNULL_END
