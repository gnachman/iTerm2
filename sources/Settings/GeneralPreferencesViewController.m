//
//  GeneralPreferencesViewController.m
//  iTerm
//
//  Created by George Nachman on 4/6/14.
//
//

#import "GeneralPreferencesViewController.h"
#import "iTermManualAIModelsPanelController.h"

#import "iTermMigrationHelper.h"
#import "SFSymbolEnum/SFSymbolEnum.h"
#import "NSBundle+iTerm.h"
#import "NSImage+iTerm.h"
#import "NSTextField+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "PasteboardHistory.h"
#import "RegexKitLite.h"
#import "WindowArrangements.h"
#import "iTerm2SharedARC-Swift.h"
#import "TaskNotifier.h"
#import "iTermSlider.h"
#import "NSObject+iTerm.h"
#import "iTermAPIHelper.h"
#import "iTermAdvancedGPUSettingsViewController.h"
#import "iTermApplicationDelegate.h"
#import "iTermBuriedSessions.h"
#import "iTermHotKeyController.h"
#import "iTermNotificationCenter.h"
#import "iTermPreferenceDidChangeNotification.h"
#import "iTermRemotePreferences.h"
#import "iTermScriptsMenuController.h"
#import "iTermShellHistoryController.h"
#import "iTermUserDefaults.h"
#import "iTermUserDefaultsObserver.h"
#import "iTermWarning.h"
#import <SSKeychain/SSKeychain.h>

@interface GeneralPreferencesViewController () <NSTextFieldDelegate>
@end

enum {
    kUseSystemWindowRestorationSettingTag = 0,
    kOpenDefaultWindowArrangementTag = 1,
    kDontOpenAnyWindowsTag= 2
};

static NSString *const kAIDefaultModelProviderPrefix = @"provider:";
static NSString *const kAIDefaultModelManualPrefix = @"manual:";


@interface GeneralPreferencesViewController () <iTermManualAIModelsPanelDelegate>
@end

@implementation GeneralPreferencesViewController {
    BOOL _awoken;
    // Retained while their sheets are presented (table delegate/dataSource are
    // weak, so nothing else keeps these alive).
    iTermManualAIModelsPanelController *_manualModelsPanel;
    iTermManualAIModelEditorController *_manualModelEditor;
    // open bookmarks when iterm starts
    IBOutlet NSButton *_openBookmark;
    IBOutlet NSButton *_advancedGPUPrefsButton;

    // Open saved window arrangement at startup
    IBOutlet NSPopUpButton *_openWindowsAtStartup;
    IBOutlet NSTextField *_openWindowsAtStartupLabel;
    IBOutlet NSButton *_alwaysOpenWindowAtStartup;
    IBOutlet NSTextField *_alwaysOpenLegend;
    IBOutlet NSButton *_restoreWindowsToSameSpaces;

    IBOutlet NSMenuItem *_openDefaultWindowArrangementItem;

    // Quit when all windows are closed
    IBOutlet NSButton *_quitWhenAllWindowsClosed;

    // Confirm closing multiple sessions
    IBOutlet id _confirmClosingMultipleSessions;

    // Warn when quitting
    IBOutlet id _promptOnQuit;
    IBOutlet NSButton *_evenIfThereAreNoWindows;

    // Instant replay memory usage.
    IBOutlet NSTextField *_irMemory;
    IBOutlet NSTextField *_irMemoryLabel;

    // Save copy paste history
    IBOutlet NSButton *_savePasteHistory;

    // Use GPU?
    IBOutlet NSButton *_gpuRendering;
    IBOutlet NSButton *_advancedGPU;
    iTermAdvancedGPUSettingsWindowController *_advancedGPUWindowController;

    IBOutlet NSButton *_maximizeThroughput;
    IBOutlet NSSlider *_maximumConcurrentTokenExecutions;
    IBOutlet NSButton *_maximumConcurrentTokenExecutionsAutomatic;
    IBOutlet NSButton *_enableAPI;
    IBOutlet NSPopUpButton *_apiPermission;
    IBOutlet NSButton *_browserScriptingPermissions;

    // Enable bonjour
    IBOutlet NSButton *_enableBonjour;

    IBOutlet NSButton *_notifyOnlyCriticalShellIntegrationUpdates;

    // Check for updates automatically
    IBOutlet NSButton *_checkUpdate;

    // Prompt for test-release updates
    IBOutlet NSButton *_checkTestRelease;

    // Warning that nightly builds can't update to beta/release
    IBOutlet NSTextField *_nightlyBuildNotice;

    // Load prefs from custom folder
    IBOutlet NSButton *_loadPrefsFromCustomFolder;  // Should load?
    IBOutlet NSTextField *_prefsCustomFolder;  // Path or URL text field
    IBOutlet NSImageView *_prefsDirWarning;  // Image shown when path is not writable
    IBOutlet NSButton *_browseCustomFolder;  // Push button to open file browser
    IBOutlet NSButton *_pushToCustomFolder;  // Push button to copy local to remote
    IBOutlet NSPopUpButton *_saveChanges;  // Save settings to folder when
    IBOutlet NSTextField *_saveChangesLabel;

    IBOutlet NSButton *_useCustomScriptsFolder;
    IBOutlet NSTextField *_customScriptsFolder;
    IBOutlet NSImageView *_customScriptsFolderWarning;
    IBOutlet NSButton *_browseCustomScriptsFolder;

    // Copy to clipboard on selection
    IBOutlet NSButton *_selectionCopiesText;

    // Copy includes trailing newline
    IBOutlet NSButton *_copyLastNewline;

    // Triple click selects full, wrapped lines.
    IBOutlet NSButton *_tripleClickSelectsFullLines;

    // Double click perform smart selection
    IBOutlet NSButton *_doubleClickPerformsSmartSelection;

    // Allow clipboard access by terminal applications
    IBOutlet NSButton *_allowClipboardAccessFromTerminal;

    // Characters considered part of word
    IBOutlet NSTextField *_wordChars;
    IBOutlet NSTextField *_wordCharsRegex;
    IBOutlet NSTextField *_wordCharsLabel;
    IBOutlet NSPopUpButton *_wordMode;

    // Smart window placement
    IBOutlet NSButton *_smartPlacement;
    IBOutlet NSButton *_useAutoSaveFrames;
    IBOutlet NSButton *_rememberPositionOnly;
    IBOutlet NSButton *_defaultPositioning;
    IBOutlet NSView *_placementContainer;

    // Adjust window size when changing font size
    IBOutlet NSButton *_adjustWindowForFontSizeChange;

    // Zoom vertically only
    IBOutlet NSButton *_maxVertically;

    IBOutlet NSButton *_separateWindowTitlePerTab;

    // Lion-style fullscreen
    IBOutlet NSButton *_lionStyleFullscreen;

    // Open tmux windows in [windows, tabs]
    IBOutlet NSButton *_openTmuxWindowsAsTabsInAttachingWindow;
    IBOutlet NSTextField *_whenAttachingTmuxLabel;
    IBOutlet NSPopUpButton *_openUnrecognizedTmuxWindowsIn;

    // Hide the tmux client session
    IBOutlet NSButton *_autoHideTmuxClientSession;
    
    IBOutlet NSButton *_useTmuxProfile;
    IBOutlet NSButton *_useTmuxStatusBar;

    IBOutlet NSTextField *_tmuxPauseModeAgeLimit;
    IBOutlet NSButton *_unpauseTmuxAutomatically;
    IBOutlet NSButton *_tmuxWarnBeforePausing;

    IBOutlet NSButton *_syncTmuxClipboard;

    IBOutlet NSTabView *_tabView;

    IBOutlet NSButton *_enterCopyModeAutomatically;
    IBOutlet NSButton *_warningButton;
    iTermUserDefaultsObserver *_observer;

    IBOutlet NSButton *_clickToSelectCommand;
    IBOutlet NSButton *_wrapDroppedFilenamesInQuotesWhenPasting;

    IBOutlet NSPopUpButton *_allowsSendingClipboardContents;
    IBOutlet NSTextField *_allowsSendingClipboardContentsLabel;

    IBOutlet NSButton *_disableConfirmationOnShutdown;

    IBOutlet NSButton *_openAIAPIKey;
    IBOutlet NSTextField *_openAIAPIKeyLabel;
    NSMutableArray<NSSecureTextField *> *_aiAPIKeySheetFields;

    IBOutlet NSPopUpButton *_promptSelector;
    IBOutlet NSTextView *_aiPrompt;
    IBOutlet NSImageView *_aiPromptWarning;  // Image shown when prompt lacks \(ai.prompt)

    BOOL _customScriptsFolderDidChange;

    IBOutlet NSButton *_resetAIPrompt;
    IBOutlet NSTextField *_aiTimeout;
    IBOutlet NSButton *_automaticallyUpdateAIModels;
    IBOutlet NSButton *_updateAIModelsNowButton;

    IBOutlet NSTextField *_aiPluginLabel;
    IBOutlet NSButton *_enableAI;
    IBOutlet NSTextField *_pluginStatus;
    IBOutlet NSButton *_installPluginButton;
    BOOL _pluginOK;

    IBOutlet NSButton *_useRecommendedModel;
    IBOutlet NSButton *_manualAIConfiguration;
    IBOutlet NSPopUpButton *_aiVendor;
    // Shown, overlapping the "runs on-device" hint, only when the built-in Ollama
    // vendor is the default: its models are discovered from the local server, so
    // the user picks the regular and budget models here (there is no sane
    // automatic choice). See updateLocalModelSettingsUI.
    IBOutlet NSView *_localModelSettingsView;
    IBOutlet NSPopUpButton *_ollamaRegularModelPopup;
    IBOutlet NSPopUpButton *_ollamaBudgetModelPopup;
    IBOutlet NSButton *_aiSafetyCheck;
    IBOutlet NSButton *_aiZeroDataRetention;

    IBOutlet NSTextField *_checkTerminalStateLabel; // Check Terminal State
    IBOutlet NSPopUpButton *_checkTerminalStateButton;
    IBOutlet NSTextField *_runCommandsLabel; // Run Commands
    IBOutlet NSPopUpButton *_runCommandsButton;
    IBOutlet NSTextField *_viewHistoryLabel; // View History
    IBOutlet NSPopUpButton *_viewHistoryButton;
    IBOutlet NSTextField *_writeToClipboardLabel; // Write to the Clipboard
    IBOutlet NSPopUpButton *_writeToClipboardButton;
    IBOutlet NSTextField *_controlTerminalLabel; // Control Terminal
    IBOutlet NSPopUpButton *_controlTerminalButton;
    IBOutlet NSTextField *_viewManpagesLabel; // View Manpages
    IBOutlet NSPopUpButton *_viewManpagesButton;
    IBOutlet NSTextField *_writeToFilesystemLabel; // View Manpages
    IBOutlet NSPopUpButton *_writeToFilesystemButton;
    IBOutlet NSTextField *_actInWebBrowserLabel; // Act in web browser
    IBOutlet NSPopUpButton *_actInWebBrowserButton;
    IBOutlet NSButton *_aiCompletions;

    IBOutlet NSButton *_enableRTL;
    IBOutlet NSButton *_sshIntegrationForURLs;

    NSString *_lastModel;

    IBOutlet NSTextField *_mainAIAPIKeyHint;
}

- (instancetype)initWithNibName:(NSString *)nibNameOrNil bundle:(NSBundle *)nibBundleOrNil {
    self = [super initWithNibName:nibNameOrNil bundle:nibBundleOrNil];
    if (self) {
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(savedArrangementChanged:)
                                                     name:kSavedArrangementDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(didRevertPythonAuthenticationMethod:)
                                                     name:iTermAPIHelperDidDetectChangeOfPythonAuthMethodNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(updateAlwaysOpenLegend)
                                                     name:iTermSessionBuriedStateChangeTabNotification
                                                   object:nil];
        _observer = [[iTermUserDefaultsObserver alloc] init];
        __weak __typeof(self) weakSelf = self;
        [_observer observeKey:@"NSQuitAlwaysKeepsWindows" block:^{
            [weakSelf updateEnabledState];
        }];

        static iTermUserDefaultsObserver *gRemotePrefsObserver;
        gRemotePrefsObserver = [[iTermUserDefaultsObserver alloc] init];
        [gRemotePrefsObserver observeKey:kPreferenceKeyCustomFolder block:^{
            DLog(@"Remote prefs changed from\n%@", [NSThread callStackSymbols]);
        }];
        [gRemotePrefsObserver observeKey:kPreferenceKeyLoadPrefsFromCustomFolder block:^{
            [weakSelf loadPrefsFromCustomFolderDidChangeByUI:NO];
        }];
    }
    return self;
}

- (void)dealloc {
    // Selector-based observers are auto-removed on macOS 10.11+, but be explicit
    // and uniform: this removes all of this controller's notification observations
    // (the arrangement/auth/buried-state ones registered above and the Ollama
    // model-cache one in setupDefaultAIModelSelector) in one place.
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)awakeFromNib {
    if (_awoken) {
        // View-based NSTableView lazily unarchives each NSTableCellView prototype
        // from an inline nib using File’s Owner as the nib owner, which causes a
        // second -awakeFromNib on this controller. Idempotency is required.
        return;
    }
    _awoken = YES;

    [self setupDefaultAIModelSelector];
    PreferenceInfo *info;

    __weak __typeof(self) weakSelf = self;
    [self defineControl:_openBookmark
                    key:kPreferenceKeyOpenBookmark
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_openWindowsAtStartup
                           key:kPreferenceKeyOpenArrangementAtStartup
                   relatedView:_openWindowsAtStartupLabel
                          type:kPreferenceInfoTypeCheckbox
                settingChanged:^(id sender) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        switch ([strongSelf->_openWindowsAtStartup selectedTag]) {
            case kUseSystemWindowRestorationSettingTag:
                [strongSelf setBool:NO forKey:kPreferenceKeyOpenArrangementAtStartup];
                [strongSelf setBool:NO forKey:kPreferenceKeyOpenNoWindowsAtStartup];
                break;

            case kOpenDefaultWindowArrangementTag:
                [strongSelf setBool:YES forKey:kPreferenceKeyOpenArrangementAtStartup];
                [strongSelf setBool:NO forKey:kPreferenceKeyOpenNoWindowsAtStartup];
                break;

            case kDontOpenAnyWindowsTag:
                [strongSelf setBool:NO forKey:kPreferenceKeyOpenArrangementAtStartup];
                [strongSelf setBool:YES forKey:kPreferenceKeyOpenNoWindowsAtStartup];
                break;
        }
        [strongSelf updateEnabledState];
    } update:^BOOL{
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return NO;
        }
        if ([strongSelf boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]) {
            [strongSelf->_openWindowsAtStartup selectItemWithTag:kDontOpenAnyWindowsTag];
        } else if ([WindowArrangements count] &&
                   [self boolForKey:kPreferenceKeyOpenArrangementAtStartup]) {
            [strongSelf->_openWindowsAtStartup selectItemWithTag:kOpenDefaultWindowArrangementTag];
        } else {
            [strongSelf->_openWindowsAtStartup selectItemWithTag:kUseSystemWindowRestorationSettingTag];
        }
        [strongSelf updateEnabledState];
        return YES;
    }];
    info.hasDefaultValue = ^BOOL{
        return [weakSelf boolForKey:kPreferenceKeyOpenArrangementAtStartup] == NO && [weakSelf boolForKey:kPreferenceKeyOpenNoWindowsAtStartup] == NO;
    };
    [self updateNonDefaultIndicatorVisibleForInfo:info];

    [_openDefaultWindowArrangementItem setEnabled:[WindowArrangements count] > 0];

    [self defineControl:_restoreWindowsToSameSpaces
                    key:kPreferenceKeyRestoreWindowsToSameSpaces
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_alwaysOpenWindowAtStartup
                    key:kPreferenceKeyAlwaysOpenWindowAtStartup
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self updateAlwaysOpenLegend];

    [self defineControl:_quitWhenAllWindowsClosed
                    key:kPreferenceKeyQuitWhenAllWindowsClosed
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_confirmClosingMultipleSessions
                    key:kPreferenceKeyConfirmClosingMultipleTabs
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_promptOnQuit
                           key:kPreferenceKeyPromptOnQuit
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^{
        [weakSelf updateEnabledState];
    };

    [self defineControl:_disableConfirmationOnShutdown
                    key:kPreferenceKeyNeverBlockSystemShutdown
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_evenIfThereAreNoWindows
                    key:kPreferenceKeyPromptOnQuitEvenIfThereAreNoWindows
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_irMemory
                           key:kPreferenceKeyInstantReplayMemoryMegabytes
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.InstantReplayMemoryLimit", nil, [NSBundle mainBundle], @"Instant Replay memory usage limit", @"Label for the Instant Replay memory limit setting")
                          type:kPreferenceInfoTypeIntegerTextField];
    info.range = NSMakeRange(0, 1000);

    info = [self defineControl:_savePasteHistory
                           key:kPreferenceKeySavePasteAndCommandHistory
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() {
        [[iTermShellHistoryController sharedInstance] backingStoreTypeDidChange];
    };

    info = [self defineControl:_gpuRendering
                           key:kPreferenceKeyUseMetal
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        [weakSelf updateAdvancedGPUEnabled];
    };

    info = [self defineControl:_enableAPI
                           key:kPreferenceKeyEnableAPIServer
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.customSettingChangedHandler = ^(id sender) {
        [weakSelf enableAPISettingDidChange];
    };
    [iTermPreferenceDidChangeNotification subscribe:self
                                              block:^(iTermPreferenceDidChangeNotification * _Nonnull notification) {
        if ([notification.key isEqualToString:kPreferenceKeyEnableAPIServer]) {
            __typeof(self) strongSelf = weakSelf;
            if (strongSelf) {
                strongSelf->_enableAPI.state = NSControlStateValueOn;
            }
        }
    }];

    info = [self defineControl:_apiPermission
                           key:kPreferenceKeyAPIAuthentication
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.APIAuthMethod", nil, [NSBundle mainBundle], @"Authentication method for Python API", @"Label for the Python API authentication method setting")
                          type:kPreferenceInfoTypePopup];
    info.syntheticGetter = ^id{
        return @([iTermAPIHelper requireApplescriptAuth] ? 0 : 1);
    };
    info.syntheticSetter = ^(NSNumber *newValue) {
        const BOOL useApplescript = (newValue.intValue == 0);
        [iTermAPIHelper setRequireApplescriptAuth:useApplescript
                                           window:self.view.window];
        [weakSelf updateAPIEnabledState];
    };
    info.shouldBeEnabled = ^BOOL{
        return [weakSelf boolForKey:kPreferenceKeyEnableAPIServer];
    };

    [self addViewToSearchIndex:_browserScriptingPermissions
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ScriptingPermissions", nil, [NSBundle mainBundle], @"Permissions for scripts and remote hosts", @"Search index display name for the panel listing websites where Python API scripts may load URLs or run JavaScript in a browser session, and remote hosts always allowed to use the iTerm2 API over SSH integration")
                       phrases:@[ @"Python API browser JavaScript load URL allowed websites",
                                  @"ssh", @"it2", @"remote", @"always allow", @"api access over ssh" ]
                           key:nil];

    _advancedGPUWindowController = [[iTermAdvancedGPUSettingsWindowController alloc] initWithWindowNibName:@"iTermAdvancedGPUSettingsWindowController"];
    [_advancedGPUWindowController.window orderOut:nil];
    _advancedGPUWindowController.viewController.disableWhenDisconnected.target = self;
    _advancedGPUWindowController.viewController.disableWhenDisconnected.action = @selector(settingChanged:);
    info = [self defineUnsearchableControl:_advancedGPUWindowController.viewController.disableWhenDisconnected
                                       key:kPreferenceKeyDisableMetalWhenUnplugged
                                      type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermMetalSettingsDidChangeNotification object:nil];
    };

    _advancedGPUWindowController.viewController.disableInLowPowerMode.target = self;
    _advancedGPUWindowController.viewController.disableInLowPowerMode.action = @selector(settingChanged:);
    info = [self defineUnsearchableControl:_advancedGPUWindowController.viewController.disableInLowPowerMode
                                       key:kPreferenceKeyDisableInLowPowerMode
                                      type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermMetalSettingsDidChangeNotification object:nil];
    };

    _advancedGPUWindowController.viewController.preferIntegratedGPU.target = self;
    _advancedGPUWindowController.viewController.preferIntegratedGPU.action = @selector(settingChanged:);
    info = [self defineUnsearchableControl:_advancedGPUWindowController.viewController.preferIntegratedGPU
                                       key:kPreferenceKeyPreferIntegratedGPU
                                      type:kPreferenceInfoTypeCheckbox];
    // Without this the binding enables the checkbox, undoing the sheet's check, and it could be
    // toggled on a Mac with only one GPU.
    const BOOL canPreferIntegratedGPU = [iTermAdvancedGPUSettingsViewController canPreferIntegratedGPU];
    info.shouldBeEnabled = ^BOOL{
        return canPreferIntegratedGPU;
    };
    [self updateEnabledStateForInfo:info];
    info.observer = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermMetalSettingsDidChangeNotification object:nil];
    };
    info.onChange = ^{
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.RestartRequired", nil, [NSBundle mainBundle], @"You must restart iTerm2 for this change to take effect.", @"Warning that a setting change requires restarting iTerm2")
                                   actions:@[ iTermLocalizedOK() ]
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                    window:nil];
    };


    [self addViewToSearchIndex:_advancedGPUPrefsButton
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AdvancedGPUSettings", nil, [NSBundle mainBundle], @"Advanced GPU settings", @"Search index display name for advanced GPU settings")
                       phrases:@[ _advancedGPUWindowController.viewController.disableWhenDisconnected.title,
                                  _advancedGPUWindowController.viewController.disableInLowPowerMode.title,
                                  _advancedGPUWindowController.viewController.preferIntegratedGPU.title ]
                           key:nil];

    info = [self defineControl:_maximizeThroughput
                           key:kPreferenceKeyMaximizeThroughput
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermMetalSettingsDidChangeNotification object:nil];
    };

    [self defineMaximumConcurrentTokenExecutionsControls];

    [self defineControl:_enableBonjour
                    key:kPreferenceKeyAddBonjourHostsToProfiles
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_notifyOnlyCriticalShellIntegrationUpdates
                    key:kPreferenceKeyNotifyOnlyForCriticalShellIntegrationUpdates
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_checkUpdate
                    key:kPreferenceKeyCheckForUpdatesAutomatically
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    if ([NSBundle it_isNightlyBuild]) {
        _checkTestRelease.enabled = NO;
    } else {
        _nightlyBuildNotice.hidden = YES;
    }
    [self defineControl:_checkTestRelease
                    key:kPreferenceKeyCheckForTestReleases
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    // ---------------------------------------------------------------------------------------------
    info = [self defineControl:_useCustomScriptsFolder
                           key:kPreferenceKeyUseCustomScriptsFolder
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() {
        [self useCustomScriptsFolderDidChange];
        [weakSelf customScriptsFolderDidChange];
        [weakSelf postCustomScriptsFolderDidChangeNotificationIfNeeded];
    };
    info.observer = ^() { [self updateCustomScriptsFolderViews]; };

    info = [self defineControl:_customScriptsFolder
                           key:kPreferenceKeyCustomScriptsFolder
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.CustomScriptsFolder", nil, [NSBundle mainBundle], @"Custom folder for Python API scripts", @"Label for the custom scripts folder setting")
                          type:kPreferenceInfoTypeStringTextField];
    info.shouldBeEnabled = ^BOOL() {
        return [iTermPreferences boolForKey:kPreferenceKeyUseCustomScriptsFolder];
    };
    info.onChange = ^() {
        [self updateCustomScriptsFolderViews];
        [weakSelf customScriptsFolderDidChange];
    };
    info.controlTextDidEndEditing = ^(NSNotification *notif) {
        // Post here instead of onChange since a patial path, like "/", would kick off a very slow
        // recursive search for scripts.
        [weakSelf postCustomScriptsFolderDidChangeNotificationIfNeeded];
    };
    [self updateCustomScriptsFolderViews];

    // ---------------------------------------------------------------------------------------------
    info = [self defineControl:_loadPrefsFromCustomFolder
                           key:kPreferenceKeyLoadPrefsFromCustomFolder
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^() { [self loadPrefsFromCustomFolderDidChangeByUI:YES]; };
    info.observer = ^() { [self updateRemotePrefsViews]; };

    info = [self defineControl:_saveChanges
                           key:kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection
                   relatedView:_saveChangesLabel
                          type:kPreferenceInfoTypePopup];
    // Called when user interacts with control
    info.customSettingChangedHandler = ^(id sender) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [[iTermUserDefaults userDefaults] setBool:YES forKey:kPreferenceKeyNeverRemindPrefsChangesLostForFileHaveSelection];
        [[iTermUserDefaults userDefaults] setObject:@([strongSelf->_saveChanges selectedTag])
                                                  forKey:kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection];
    };

    // Called on programmatic change (e.g., selecting a different profile. Returns YES to avoid
    // normal code path.
    info.onUpdate = ^BOOL () {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return NO;
        }
        NSUserDefaults *userDefaults = [iTermUserDefaults userDefaults];
        NSUInteger tag = iTermPreferenceSavePrefsModeNever;
        if ([userDefaults boolForKey:kPreferenceKeyNeverRemindPrefsChangesLostForFileHaveSelection]) {
            tag = [userDefaults integerForKey:kPreferenceKeyNeverRemindPrefsChangesLostForFileSelection];
        }
        [strongSelf->_saveChanges selectItemWithTag:tag];
        return YES;
    };
    info.onUpdate();

    // ---------------------------------------------------------------------------------------------
    info = [self defineUnsearchableControl:_prefsCustomFolder
                                       key:kPreferenceKeyCustomFolder
                                      type:kPreferenceInfoTypeStringTextField];
    info.shouldBeEnabled = ^BOOL() {
        return [iTermPreferences boolForKey:kPreferenceKeyLoadPrefsFromCustomFolder];
    };
    info.onChange = ^() {
        DLog(@"prefsCustomFolder did change");
        [iTermRemotePreferences sharedInstance].customFolderChanged = YES;
        [self updateRemotePrefsViews];
    };
    [self updateRemotePrefsViews];

    // ---------------------------------------------------------------------------------------------
    [self defineControl:_selectionCopiesText
                    key:kPreferenceKeySelectionCopiesText
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_copyLastNewline
                    key:kPreferenceKeyCopyLastNewline
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_allowClipboardAccessFromTerminal
                    key:kPreferenceKeyAllowClipboardAccessFromTerminal
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_wordMode
                            key:kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode
                    relatedView:nil
                           type:kPreferenceInfoTypePopup];
    info.observer = ^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        BOOL isRegexMode = ([strongSelf unsignedIntegerForKey:kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode] == iTermSelectionWordModeRegularExpression);
        // Show/hide the appropriate text field based on mode
        strongSelf->_wordChars.hidden = isRegexMode;
        strongSelf->_wordCharsRegex.hidden = !isRegexMode;
    };

    [self defineControl:_wordChars
                    key:kPreferenceKeyCharactersConsideredPartOfAWordForSelection
            relatedView:_wordCharsLabel
                   type:kPreferenceInfoTypeStringTextField];

    [self defineControl:_wordCharsRegex
                    key:kPreferenceKeyWordSelectionRegexPattern
            relatedView:_wordCharsLabel
                   type:kPreferenceInfoTypeStringTextField];

    // Set initial visibility based on current mode
    {
        BOOL isRegexMode = ([self unsignedIntegerForKey:kPreferenceKeyCharactersConsideredPartOfAWordForSelectionMode] == iTermSelectionWordModeRegularExpression);
        _wordChars.hidden = isRegexMode;
        _wordCharsRegex.hidden = !isRegexMode;
    }

    [self defineControl:_tripleClickSelectsFullLines
                    key:kPreferenceKeyTripleClickSelectsFullWrappedLines
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    info = [self defineControl:_doubleClickPerformsSmartSelection
                           key:kPreferenceKeyDoubleClickPerformsSmartSelection
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.observer = ^{
        __strong __typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        BOOL enabled = ![strongSelf boolForKey:kPreferenceKeyDoubleClickPerformsSmartSelection];
        strongSelf->_wordChars.enabled = enabled;
        strongSelf->_wordCharsRegex.enabled = enabled;
        strongSelf->_wordCharsLabel.labelEnabled = enabled;
        strongSelf->_wordMode.enabled = enabled;
    };
    [self defineControl:_enterCopyModeAutomatically
                    key:kPreferenceKeyEnterCopyModeAutomatically
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_clickToSelectCommand
                    key:kPreferenceKeyClickToSelectCommand
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_wrapDroppedFilenamesInQuotesWhenPasting
                    key:kPreferenceKeyWrapDroppedFilenamesInQuotesWhenPasting
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_placementContainer
                           key:kPreferenceKeyWindowPlacement
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.NewWindowPlacement", nil, [NSBundle mainBundle], @"New window placement", @"Label for the new window placement setting")
                          type:kPreferenceInfoTypeRadioButton];

    [self defineControl:_adjustWindowForFontSizeChange
                    key:kPreferenceKeyAdjustWindowForFontSizeChange
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_maxVertically
                    key:kPreferenceKeyMaximizeVerticallyOnly
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_lionStyleFullscreen
                    key:kPreferenceKeyLionStyleFullscreen
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_separateWindowTitlePerTab
                    key:kPreferenceKeySeparateWindowTitlePerTab
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_openTmuxWindowsAsTabsInAttachingWindow
                           key:kPreferenceKeyOpenTmuxWindowsAsTabsInAttachingWindow
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.syntheticGetter = ^id{
        const iTermOpenTmuxWindowsMode mode = (iTermOpenTmuxWindowsMode)[iTermPreferences unsignedIntegerForKey:kPreferenceKeyOpenTmuxWindowsIn];
        return @(mode == kOpenTmuxWindowsAsNativeTabsInExistingWindow);
    };
    info.syntheticSetter = ^(id newValue) {
        __strong __typeof(self) strongSelf = weakSelf;
        if ([NSNumber castFrom:newValue].boolValue) {
            [iTermPreferences setUnsignedInteger:kOpenTmuxWindowsAsNativeTabsInExistingWindow
                                          forKey:kPreferenceKeyOpenTmuxWindowsIn];
        } else if (strongSelf) {
            [iTermPreferences setUnsignedInteger:strongSelf->_openUnrecognizedTmuxWindowsIn.selectedTag
                                          forKey:kPreferenceKeyOpenTmuxWindowsIn];
        }
    };
    info = [self defineControl:_openUnrecognizedTmuxWindowsIn
                           key:kPreferenceKeyOpenUnrecognizedTmuxWindowsIn
                   relatedView:_whenAttachingTmuxLabel
                          type:kPreferenceInfoTypePopup];
    info.syntheticGetter = ^id{
        const iTermOpenTmuxWindowsMode mode = (iTermOpenTmuxWindowsMode)[iTermPreferences unsignedIntegerForKey:kPreferenceKeyOpenTmuxWindowsIn];
        if (mode == kOpenTmuxWindowsAsNativeTabsInExistingWindow) {
            return @(kOpenTmuxWindowsAsNativeTabsInNewWindow);
        }
        return @(mode);
    };
    info.syntheticSetter = ^(id newValue) {
        [iTermPreferences setUnsignedInteger:[NSNumber castFrom:newValue].unsignedIntegerValue
                                      forKey:kPreferenceKeyOpenTmuxWindowsIn];
    };
    info.shouldBeEnabled = ^BOOL{
        const iTermOpenTmuxWindowsMode mode = (iTermOpenTmuxWindowsMode)[iTermPreferences unsignedIntegerForKey:kPreferenceKeyOpenTmuxWindowsIn];
        return (mode != kOpenTmuxWindowsAsNativeTabsInExistingWindow);
    };
    // Depend on the user defaults key, not the phony one, since it uses a User Defaults Observer to cause updates.
    [info addShouldBeEnabledDependencyOnSetting:kPreferenceKeyOpenTmuxWindowsIn
                                     controller:self];
    // This is how it was done before the great refactoring, but I don't see why it's needed.
    info.onChange = ^() { [weakSelf postRefreshNotification]; };
    [self updateEnabledStateForInfo:info];

    [self defineControl:_autoHideTmuxClientSession
                    key:kPreferenceKeyAutoHideTmuxClientSession
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_useTmuxProfile
                    key:kPreferenceKeyUseTmuxProfile
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_useTmuxStatusBar
                    key:kPreferenceKeyUseTmuxStatusBar
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    [self defineControl:_tmuxPauseModeAgeLimit
                    key:kPreferenceKeyTmuxPauseModeAgeLimit
            displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.TmuxPauseAgeLimit", nil, [NSBundle mainBundle], @"Pause a tmux pane if it would take more than this many seconds to catch up.", @"Label for the tmux pause age limit setting")
                   type:kPreferenceInfoTypeUnsignedIntegerTextField];
    [self defineControl:_unpauseTmuxAutomatically
                    key:kPreferenceKeyTmuxUnpauseAutomatically
            displayName:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_tmuxWarnBeforePausing
                    key:kPreferenceKeyTmuxWarnBeforePausing
            displayName:nil
                   type:kPreferenceInfoTypeCheckbox];
    [self defineControl:_syncTmuxClipboard
                    key:kPreferenceKeyTmuxSyncClipboard
            displayName:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_allowsSendingClipboardContents
                           key:kPreferenceKeyPhonyAllowSendingClipboardContents
                   relatedView:_allowsSendingClipboardContentsLabel
                          type:kPreferenceInfoTypePopup];
    info.syntheticGetter = ^id{
        return @([iTermPasteboardReporter configuration]);
    };
    info.syntheticSetter = ^(NSNumber *newValue) {
        [iTermPasteboardReporter setConfiguration:newValue.intValue];
    };
    PreferenceInfo *allowSendingClipboardInfo = info;

    /// -------

    [self addViewToSearchIndex:_openAIAPIKey
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ManageAIAPIKeys", nil, [NSBundle mainBundle], @"Manage AI API Keys", @"Title for the AI API keys management UI")
                       phrases:@[ @"Set API key for AI",
                                   @"OpenAI Anthropic Gemini DeepSeek API keys" ]
                           key:kPreferenceKeyAIAPIKey];

    info = [self defineControl:_aiPrompt
                           key:kPreferenceKeyAIPromptPlaceholder
                   relatedView:_promptSelector
                          type:kPreferenceInfoTypeStringTextView];
    info.observer = ^{
        [weakSelf updateAIPromptWarning];
    };
    info.syntheticGetter = ^id{
        NSString *key = [weakSelf keyForCurrentlySelectedAIPrompt];
        return [iTermPreferences stringForKey:key];
    };
    info.syntheticSetter = ^(id newValue) {
        NSString *key = [weakSelf keyForCurrentlySelectedAIPrompt];
        [iTermPreferences setWithoutSideEffectsObject:newValue forKey:key];
    };

    info = [self defineControl:_checkTerminalStateButton
                           key:kPreferenceKeyAIPermissionCheckTerminalState
                   relatedView:_checkTerminalStateLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_runCommandsButton
                           key:kPreferenceKeyAIPermissionRunCommands
                   relatedView:_runCommandsLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_viewHistoryButton
                           key:kPreferenceKeyAIPermissionViewHistory
                   relatedView:_viewHistoryLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_writeToClipboardButton
                           key:kPreferenceKeyAIPermissionWriteToClipboard
                   relatedView:_writeToClipboardLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_controlTerminalButton
                           key:kPreferenceKeyAIPermissionControlTerminal
                   relatedView:_controlTerminalLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_viewManpagesButton
                           key:kPreferenceKeyAIPermissionViewManpages
                   relatedView:_viewManpagesLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_writeToFilesystemButton
                           key:kPreferenceKeyAIPermissionWriteToFilesystem
                   relatedView:_writeToFilesystemLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    info = [self defineControl:_actInWebBrowserButton
                           key:kPreferenceKeyAIPermissionActInWebBrowser
                   relatedView:_actInWebBrowserLabel
                          type:kPreferenceInfoTypeUnsignedIntegerPopup];

    [_observer observeKey:kPreferenceKeyUseRecommendedAIModel block:^{
        [weakSelf reloadDefaultAIModelPopup];
        [weakSelf updateCoarseAIModelSettingsEnabled];
    }];
    [_observer observeKey:kPreferenceKeyAIVendor block:^{
        [weakSelf reloadDefaultAIModelPopup];
    }];
    [_observer observeKey:kPreferenceKeyAIModel block:^{
        [weakSelf reloadDefaultAIModelPopup];
    }];
    [_observer observeKey:kPreferenceKeyAIManualModelConfigurations block:^{
        [weakSelf reloadDefaultAIModelPopup];
    }];
    [self addViewToSearchIndex:_aiPluginLabel
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.InstallAIPlugin", nil, [NSBundle mainBundle], @"Install AI Plugin", @"Search index display name for the install AI plugin action")
                       phrases:@[ @"AI Plugin" ]
                           key:kPhonyPreferenceKeyInstallAIPlugin];

    info = [self defineControl:_enableAI
                           key:kPreferenceKeyEnableAI
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.syntheticGetter = ^id{
        NSNumber *result = @(iTermSecureUserDefaults.instance.enableAI);
        DLog(@"enableAI=%@\n%@", result, [NSThread callStackSymbols]);
        return result;
    };
    info.syntheticSetter = ^(id newValue) {
        DLog(@"set enableAI<-%@\n%@", newValue, [NSThread callStackSymbols]);
        iTermSecureUserDefaults.instance.enableAI = [newValue boolValue];
        [weakSelf updateAIEnabled];
    };
    PreferenceInfo *enableAIInfo = info;


    info = [self defineControl:_aiCompletions
                           key:kPreferenceKeyAICompletion
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.syntheticGetter = ^id {
        return @(iTermSecureUserDefaults.instance.aiCompletionsEnabled);
    };
    info.syntheticSetter = ^(id newValue) {
        const BOOL setting = [newValue boolValue];
        if (setting == iTermSecureUserDefaults.instance.defaultValue_aiCompletionsEnabled) {
            [iTermSecureUserDefaults.instance resetAICompletionsEnabled];
        } else {
            iTermSecureUserDefaults.instance.aiCompletionsEnabled = [newValue boolValue];
        }
    };
    [self defineControl:_aiTimeout
                    key:kPreferenceKeyAITimeout
            displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AITimeout", nil, [NSBundle mainBundle], @"AI timeout", @"Label for the AI request timeout setting")
                   type:kPreferenceInfoTypeIntegerTextField];

    info = [self defineControl:_aiSafetyCheck
                           key:kPreferenceKeyAISafetyCheck
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^{
        // A choice made here is never a 3.6 setting to migrate.
        [iTermMigrationHelper noteAISafetyCheckChosenByUser];
    };

    [self defineControl:_aiZeroDataRetention
                    key:kPreferenceKeyAIZeroDataRetention
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];

    info = [self defineControl:_automaticallyUpdateAIModels
                           key:kPreferenceKeyAIModelUpdatesEnabled
                   relatedView:nil
                          type:kPreferenceInfoTypeCheckbox];
    info.onChange = ^{
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        if ([iTermPreferences boolForKey:kPreferenceKeyAIModelUpdatesEnabled]) {
            // Ticking the visible, labeled checkbox is itself consent to the
            // network fetch on this machine, so record it and skip the one-time
            // consent modal here. A different machine that syncs this preference
            // on still confirms via the modal (the existing per-machine logic).
            [iTermUserDefaults setAiModelCatalogUpdateConsent:iTermAIModelCatalogUpdateConsentGranted];
        }
    };

    // ---------------------------------------------------------------------------------------------
    [self defineControl:_enableRTL
                    key:kPreferenceKeyBidi
            relatedView:nil
                   type:kPreferenceInfoTypeCheckbox];
     [self defineControl:_sshIntegrationForURLs
                     key:kPreferenceKeySshIntegrationForURLs
             relatedView:nil
                    type:kPreferenceInfoTypeCheckbox];

    [self validatePlugin];
    [self updateEnabledState];
    [self commitControls];
    [self updateValueForInfo:allowSendingClipboardInfo];
    [self updateValueForInfo:enableAIInfo];
    [self updateAIEnabled];
}

// The single source of per-prompt metadata: the preference key plus,
// for prompts whose template must interpolate a feature-supplied
// variable, that variable's bare name (in the "ai" scope) and a
// sentence explaining what replaces it. The switch is exhaustive so
// adding a prompt forces this method to be updated; everything else
// (warning logic, reset, editor binding) derives from it. The
// \(ai.<name>) wrapper and the shared "must contain" sentence are
// composed once in updateAIPromptWarning. Out params may be NULL.
- (NSString *)keyForCurrentlySelectedAIPromptGetting:(NSString **)variableName
                                  variableExplanation:(NSString **)variableExplanation {
    NSString *name = nil;
    NSString *explanation = nil;
    NSString *key;
    switch ((iTermAIPrompt)_promptSelector.selectedTag) {
        case iTermAIPromptEngageAI:
            name = iTermAIPromptVariablePrompt;
            explanation = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.PromptEngageExplanation", nil, [NSBundle mainBundle], @"The query you enter will replace it when speaking to the AI. For example: “Write a unix command to \\(ai.prompt).”", @"Explanation of the ai.prompt variable in the AI prompt editor");
            key = kPreferenceKeyAIPrompt;
            break;
        case iTermAIPromptAIChat:
            key = kPreferenceKeyAIPromptAIChat;
            break;
        case iTermAIPromptAIChatReadOnlyTerminal:
            key = kPreferenceKeyAIPromptAIChatReadOnlyTerminal;
            break;
        case iTermAIPromptAIChatReadWriteTerminal:
            key = kPreferenceKeyAIPromptAIChatReadWriteTerminal;
            break;
        case iTermAIPromptAIChatBrowser:
            key = kPreferenceKeyAIPromptAIChatBrowser;
            break;
        case iTermAIPromptAIChatReadOnlyTerminalBrowser:
            key = kPreferenceKeyAIPromptAIChatReadOnlyTerminalBrowser;
            break;
        case iTermAIPromptAIChatReadWriteTerminalBrowser:
            key = kPreferenceKeyAIPromptAIChatReadWriteTerminalBrowser;
            break;
        case iTermAIPromptAIChatOrchestration:
            key = kPreferenceKeyAIPromptAIChatOrchestration;
            break;
        case iTermAIPromptCodeReviewSystem:
            key = kPreferenceKeyAIPromptCodeReviewSystem;
            break;
        case iTermAIPromptChatIcon:
            name = iTermAIPromptVariableSubject;
            explanation = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.PromptChatIconExplanation", nil, [NSBundle mainBundle], @"The chat’s title will replace it when speaking to the AI.", @"Explanation of the ai.subject variable in the chat-icon prompt editor");
            key = kPreferenceKeyAIPromptChatIcon;
            break;
    }
    if (variableName) {
        *variableName = name;
    }
    if (variableExplanation) {
        *variableExplanation = explanation;
    }
    return key;
}

- (NSString *)keyForCurrentlySelectedAIPrompt {
    return [self keyForCurrentlySelectedAIPromptGetting:NULL variableExplanation:NULL];
}

- (BOOL)canCustomizeAPI {
    // Only allow customization for non-default settings.
    if ([self valueOfKeyEqualsDefaultValue:kPreferenceKeyAITermURL]) {
        return NO;
    }
    if ([[self stringForKey:kPreferenceKeyAITermURL] length] == 0) {
        return NO;
    }
    return YES;
}

- (NSArray<NSNumber *> *)defaultAIModelProviderVendors {
    // Ollama is a first-class vendor: selecting it discovers the models installed
    // on the local server (localhost:11434) with their capabilities, rather than
    // resolving a static catalog model. A non-local Ollama server is still
    // configured as a manual dynamic entry.
    return @[
        @(iTermAIVendorOpenAI),
        @(iTermAIVendorAnthropic),
        @(iTermAIVendorGemini),
        @(iTermAIVendorDeepSeek),
        @(iTermAIVendorXAI),
        @(iTermAIVendorLlama)
    ];
}

- (NSString *)defaultAIModelIdentifierForProvider:(iTermAIVendor)provider {
    return [NSString stringWithFormat:@"%@%lu",
            kAIDefaultModelProviderPrefix,
            (unsigned long)provider];
}

- (NSString *)defaultAIModelIdentifierForManualModelName:(NSString *)name {
    return [NSString stringWithFormat:@"%@%@", kAIDefaultModelManualPrefix, name ?: @""];
}

- (NSString *)manualModelNameFromDefaultAIModelIdentifier:(NSString *)identifier {
    if (![identifier hasPrefix:kAIDefaultModelManualPrefix]) {
        return nil;
    }
    return [identifier substringFromIndex:kAIDefaultModelManualPrefix.length];
}

- (NSNumber *)providerFromDefaultAIModelIdentifier:(NSString *)identifier {
    if (![identifier hasPrefix:kAIDefaultModelProviderPrefix]) {
        return nil;
    }
    NSString *raw = [identifier substringFromIndex:kAIDefaultModelProviderPrefix.length];
    return @((NSUInteger)raw.integerValue);
}

- (NSString *)currentDefaultManualModelName {
    if ([self boolForKey:kPreferenceKeyUseRecommendedAIModel]) {
        return nil;
    }
    return [self stringForKey:kPreferenceKeyAIModel];
}

- (NSString *)currentEconomyModelName {
    NSString *name = [self stringForKey:kPreferenceKeyAIEconomyModelName];
    return name.length > 0 ? name : nil;
}

- (void)setCurrentEconomyModelName:(NSString *)name {
    [self setString:name ?: @"" forKey:kPreferenceKeyAIEconomyModelName];
}

- (NSDictionary *)manualAIModelConfigurationNamed:(NSString *)name
                                inConfigurations:(NSArray<NSDictionary *> *)configurations {
    if (name.length == 0) {
        return nil;
    }
    for (NSDictionary *configuration in configurations) {
        NSString *configuredName = configuration[kAIManualModelNameKey];
        if ([configuredName isKindOfClass:NSString.class] &&
            [configuredName isEqualToString:name]) {
            return configuration;
        }
    }
    return nil;
}

- (iTermAIVendor)providerForManualAIModelConfiguration:(NSDictionary *)configuration {
    const iTermAIAPI api = (iTermAIAPI)[self manualAIModelConfiguration:configuration
                                                          integerForKey:kAIManualModelAPIKey
                                                               fallback:iTermAIAPIChatCompletions];
    // Route through the same resolver LLMMetadata uses at request time so the
    // Settings label never disagrees with how the model is actually classified.
    NSString *modelName = configuration[kAIManualModelNameKey] ?: @"";
    NSString *url = configuration[kAIManualModelURLKey] ?: @"";
    return [iTermLLMMetadata vendorForManualModelWithAPI:api url:url modelName:modelName];
}

- (void)setupDefaultAIModelSelector {
    // The popup's placement/size, the adjacent label text, and whether the
    // "use recommended model" checkbox is shown all live in the XIB. Here we
    // only wire behavior (action + dynamic menu contents).
    _aiVendor.target = self;
    _aiVendor.action = @selector(defaultAIModelPopupDidChange:);

    _ollamaRegularModelPopup.target = self;
    _ollamaRegularModelPopup.action = @selector(ollamaRegularModelChanged:);
    _ollamaBudgetModelPopup.target = self;
    _ollamaBudgetModelPopup.action = @selector(ollamaBudgetModelChanged:);
    // Repopulate the Regular/Budget popups when a background /api/tags refresh
    // brings in new models (matches ChatToolbar's observer). Reference the exported
    // OllamaModelCache constant rather than a raw literal so the poster and this
    // observer can't silently drift if the name is ever changed.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(ollamaModelCacheDidChange:)
                                                 name:iTermOllamaModelCache.iTermOllamaModelCacheDidChangeNotification
                                               object:nil];

    [self addViewToSearchIndex:_aiVendor
                   displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.DefaultModelForNewChats", nil, [NSBundle mainBundle], @"Default model for new AI chats", @"Search index display name for the default AI model setting")
                       phrases:@[ @"AI default provider",
                                   @"AI manual model default" ]
                           key:kPreferenceKeyAIModel];
    [self reloadDefaultAIModelPopup];
}

// The built-in Ollama vendor discovers its models from the local server, so when
// it is the default we offer explicit Regular/Budget model pickers in place of
// the "runs on-device; no API key" hint (they occupy the same space in the XIB).
// For any other default the pickers are hidden and the normal hint shows.
- (void)updateLocalModelSettingsUI {
    const BOOL ollama = [self selectedDefaultIsOllamaVendor];
    _localModelSettingsView.hidden = !ollama;
    if (ollama) {
        // The pickers take over the space, so suppress the API-key hint that
        // updateAIAPIKeyHint would otherwise show for a keyless vendor.
        _mainAIAPIKeyHint.hidden = YES;
        [self populateOllamaModelPopups];
    }
}

// YES only when the recommended (built-in) Ollama VENDOR is the default: that is
// the sole case the Regular/Budget pickers apply to (they set the Ollama vendor's
// per-tier model prefs). A manual model - even one that routes to Ollama - has
// useRecommended=NO, so the pickers are hidden and the normal API-key hint shows.
// Read from the committed prefs, not the popup's selected item, so a stale/pending
// selection can't leave the pickers visible over a manual default.
- (BOOL)selectedDefaultIsOllamaVendor {
    return [self boolForKey:kPreferenceKeyUseRecommendedAIModel] &&
        (iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor] == iTermAIVendorLlama;
}

- (void)populateOllamaModelPopups {
    NSArray<NSString *> *names = [iTermLLMMetadata discoveredOllamaModelNames];
    [_ollamaRegularModelPopup removeAllItems];
    [_ollamaBudgetModelPopup removeAllItems];
    if (names.count == 0) {
        // Discovery pending or the server is unreachable. Show a disabled hint so
        // the space isn't empty; the observer repopulates when a refresh lands.
        NSString *noModelsHint = NSLocalizedStringWithDefaultValue(@"AISettings.OllamaNoModelsFound", nil, [NSBundle mainBundle], @"No models found (is Ollama running?)", @"Disabled popup item shown when no Ollama models have been discovered for the Regular/Budget pickers");
        [_ollamaRegularModelPopup addItemWithTitle:noModelsHint];
        [_ollamaBudgetModelPopup addItemWithTitle:noModelsHint];
        _ollamaRegularModelPopup.enabled = NO;
        _ollamaBudgetModelPopup.enabled = NO;
        return;
    }
    _ollamaRegularModelPopup.enabled = YES;
    _ollamaBudgetModelPopup.enabled = YES;
    [_ollamaRegularModelPopup addItemsWithTitles:names];
    // The budget model is optional: default it to the regular model.
    [_ollamaBudgetModelPopup addItemWithTitle:NSLocalizedStringWithDefaultValue(@"AISettings.OllamaSameAsRegular", nil, [NSBundle mainBundle], @"Same as regular model", @"Budget-model popup choice meaning reuse the regular model")];
    [_ollamaBudgetModelPopup addItemsWithTitles:names];

    NSString *regular = [self stringForKey:kPreferenceKeyAIOllamaRegularModel];
    if (regular.length > 0 && [names containsObject:regular]) {
        [_ollamaRegularModelPopup selectItemWithTitle:regular];
    } else {
        // Mirror the resolver's fallback: lexicographically first (names is sorted).
        [_ollamaRegularModelPopup selectItemAtIndex:0];
    }
    NSString *budget = [self stringForKey:kPreferenceKeyAIOllamaEconomyModel];
    if (budget.length > 0 && [names containsObject:budget]) {
        [_ollamaBudgetModelPopup selectItemWithTitle:budget];
    } else {
        [_ollamaBudgetModelPopup selectItemAtIndex:0];  // "Same as regular model"
    }
}

- (void)ollamaRegularModelChanged:(id)sender {
    [self setString:_ollamaRegularModelPopup.selectedItem.title
             forKey:kPreferenceKeyAIOllamaRegularModel];
}

- (void)ollamaBudgetModelChanged:(id)sender {
    // Index 0 is "Same as regular model", stored as an empty pref (nil economy).
    if (_ollamaBudgetModelPopup.indexOfSelectedItem <= 0) {
        [self setString:@"" forKey:kPreferenceKeyAIOllamaEconomyModel];
    } else {
        [self setString:_ollamaBudgetModelPopup.selectedItem.title
                 forKey:kPreferenceKeyAIOllamaEconomyModel];
    }
}

- (void)ollamaModelCacheDidChange:(NSNotification *)notification {
    // Discovered models from any server feed the manual section of the default
    // popup (dynamic entries are expanded to their tags), so rebuild it whenever a
    // list changes.
    [self reloadDefaultAIModelPopup];
    // The Regular/Budget pickers below are localhost-only.
    if ([notification.object isKindOfClass:[NSString class]] &&
        ![notification.object isEqual:[iTermLLMMetadata defaultOllamaEndpoint]]) {
        return;
    }
    if ([self selectedDefaultIsOllamaVendor]) {
        [self populateOllamaModelPopups];
    }
}

- (void)selectPopUpButton:(NSPopUpButton *)button representedObject:(NSString *)representedObject {
    for (NSMenuItem *item in button.itemArray) {
        if ([item.representedObject isEqual:representedObject]) {
            [button selectItem:item];
            return;
        }
    }
}

- (void)reloadDefaultAIModelPopup {
    if (!_aiVendor) {
        return;
    }

    NSString *selectedIdentifier = nil;
    if ([self boolForKey:kPreferenceKeyUseRecommendedAIModel]) {
        selectedIdentifier =
            [self defaultAIModelIdentifierForProvider:(iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor]];
    } else {
        selectedIdentifier =
            [self defaultAIModelIdentifierForManualModelName:[self stringForKey:kPreferenceKeyAIModel]];
    }

    [_aiVendor removeAllItems];
    for (NSNumber *number in [self defaultAIModelProviderVendors]) {
        iTermAIVendor provider = (iTermAIVendor)number.unsignedIntegerValue;
        [_aiVendor addItemWithTitle:[self aiAPIKeyProviderNameForVendor:provider]];
        _aiVendor.lastItem.representedObject = [self defaultAIModelIdentifierForProvider:provider];
    }

    // Every manual model appears beneath a separator. A dynamic (auto-discover)
    // Ollama entry is expanded to its discovered tag(s) here, so those are listed
    // and selectable like any other manual model - no special-casing, now that
    // Ollama is a first-class vendor. Each name is exactly what resolves at request
    // time, so selecting one always maps back to a real model.
    NSArray<iTermAIModel *> *manualModels = [iTermLLMMetadata settingsManualModels];
    if (manualModels.count > 0) {
        [_aiVendor.menu addItem:[NSMenuItem separatorItem]];
        for (iTermAIModel *model in manualModels) {
            const iTermAIVendor vendor = [iTermLLMMetadata vendorForManualModelWithAPI:model.api
                                                                                   url:model.url
                                                                             modelName:model.name];
            [_aiVendor addItemWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.DefaultModelManualTitle", nil, [NSBundle mainBundle], @"Manual: %1$@ — %2$@", @"Menu title for a manual AI model; first %@ is the model name, second is the provider"),
                                         model.name, [self aiAPIKeyProviderNameForVendor:vendor]]];
            _aiVendor.lastItem.representedObject = [self defaultAIModelIdentifierForManualModelName:model.name];
        }
    }

    [self selectPopUpButton:_aiVendor representedObject:selectedIdentifier];
    if (_aiVendor.selectedItem == nil && _aiVendor.numberOfItems > 0) {
        // The persisted default doesn't match any item right now. This is USUALLY
        // transient: a background /api/tags refresh momentarily reported zero models
        // (Ollama restart), or a dynamic tag's collision-disambiguated display name
        // changed, so the persisted whole-server/dynamic Ollama default has no menu
        // item this instant. We must NOT commit a replacement here: this method runs
        // on every cache-change notification, and persisting index 0 (OpenAI) would
        // silently reroute new chats from local Ollama to a paid cloud vendor with no
        // user action (violates "don't change defaults silently"). Show index 0
        // WITHOUT writing prefs; when discovery repopulates, the next rebuild
        // re-selects the still-persisted default. A genuine deletion is handled where
        // the user deletes the model, not here.
        [_aiVendor selectItemAtIndex:0];
    }
    [self updateAIAPIKeyHint];
}

- (void)updateAIAfterDefaultModelChange {
    [self aiModelDidChange];
    [self reloadDefaultAIModelPopup];
    [self updateAIEnabled];
}

- (void)selectProviderAsDefaultForNewChats:(iTermAIVendor)provider {
    [self setBool:YES forKey:kPreferenceKeyUseRecommendedAIModel];
    [self setObject:@(provider) forKey:kPreferenceKeyAIVendor];
    [self updateAIModelFromVendor];
    [self updateAIAfterDefaultModelChange];
}

// The resolved manual model with this (possibly disambiguated) name, or nil. Used
// to apply a dynamic-expanded discovered tag as the default, since its name is not
// a config label and so isn't found by manualAIModelConfigurationNamed:.
- (iTermAIModel *)settingsManualModelNamed:(NSString *)name {
    if (name.length == 0) {
        return nil;
    }
    for (iTermAIModel *model in [iTermLLMMetadata settingsManualModels]) {
        if ([model.name isEqualToString:name]) {
            return model;
        }
    }
    return nil;
}

// Make a resolved manual model the default for new chats. The request path uses
// the resolved model (LLMMetadata.model()) keyed on kPreferenceKeyAIModel, so the
// name is what matters; the transport prefs are set from the model to keep the
// hint/legacy path consistent.
- (void)selectManualModelAsDefaultForNewChats:(iTermAIModel *)model {
    if (!model) {
        return;
    }
    NSString *name = model.name;
    if ([name isEqualToString:[self currentEconomyModelName]]) {
        [self setCurrentEconomyModelName:nil];
    }
    [self setBool:NO forKey:kPreferenceKeyUseRecommendedAIModel];
    [self setString:name forKey:kPreferenceKeyAIModel];
    [self setString:model.url ?: @"" forKey:kPreferenceKeyAITermURL];
    [self setObject:@(model.api) forKey:kPreferenceKeyAITermAPI];
    [self setInteger:model.contextWindowTokens forKey:kPreferenceKeyAITokenLimit];
    [self setInteger:model.maxResponseTokens forKey:kPreferenceKeyAIResponseTokenLimit];
    [self setBool:model.hostedCodeInterpreterFeatureEnabled forKey:kPreferenceKeyAIFeatureHostedCodeInterpreter];
    [self setBool:model.hostedFileSearchFeatureEnabled forKey:kPreferenceKeyAIFeatureHostedFileSearch];
    [self setBool:model.hostedWebSearchFeatureEnabled forKey:kPreferenceKeyAIFeatureHostedWebSearch];
    [self setBool:model.functionCallingFeatureEnabled forKey:kPreferenceKeyAIFeatureFunctionCalling];
    [self setBool:model.streamingFeatureEnabled forKey:kPreferenceKeyAIFeatureStreamingResponses];
    [self setInteger:model.vectorStoreConfig forKey:kPreferenceKeyAIVectorStore];
    _lastModel = name;
    [self updateAIAfterDefaultModelChange];
}

- (void)selectManualConfigurationAsDefaultForNewChats:(NSDictionary *)configuration {
    if (!configuration) {
        return;
    }
    // A dynamic (auto-discover) entry has no single model name, so it can't be a
    // default: its label would be stored as an unresolvable model name. Defense in
    // depth behind the panel's disabled "Toggle Default". (The default-model popup
    // lists the EXPANDED discovered models and applies them via
    // selectManualModelAsDefaultForNewChats: instead.)
    if ([configuration[kAIManualModelDynamicModelsKey] boolValue]) {
        return;
    }
    // A model cannot be both the default and the economy model. If the model
    // becoming the default is the current economy model, drop the economy
    // designation so the invariant holds however the default was chosen (panel
    // toggle or the default-model popup).
    NSString *name = configuration[kAIManualModelNameKey];
    if ([name isKindOfClass:NSString.class] &&
        [name isEqualToString:[self currentEconomyModelName]]) {
        [self setCurrentEconomyModelName:nil];
    }
    [self setBool:NO forKey:kPreferenceKeyUseRecommendedAIModel];
    [self applyManualAIModelConfigurationToDefaults:configuration];
    [self updateAIAfterDefaultModelChange];
}

- (IBAction)updateAIModels:(id)sender {
    _updateAIModelsNowButton.enabled = NO;
    __weak __typeof(self) weakSelf = self;
    [[iTermAIModelCatalogUpdater instance] checkNowWithCompletion:^(AIModelCatalogUpdateOutcome outcome) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        // Recompute enabled state (this re-enables the button unless AI was
        // turned off while the check was running).
        [strongSelf updateAIEnabled];
        [strongSelf presentAIModelUpdateOutcome:outcome];
    }];
}

- (void)presentAIModelUpdateOutcome:(AIModelCatalogUpdateOutcome)outcome {
    NSString *title;
    switch (outcome) {
        case AIModelCatalogUpdateOutcomeUpdated:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateDownloaded", nil, [NSBundle mainBundle], @"A newer AI model list was downloaded. It will take effect the next time you launch iTerm2.", @"Alert shown after a newer AI model list was downloaded");
            break;
        case AIModelCatalogUpdateOutcomeUpToDate:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateUpToDate", nil, [NSBundle mainBundle], @"Your AI model list is already up to date.", @"Alert shown when the AI model list is already current");
            break;
        case AIModelCatalogUpdateOutcomeFailed:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateFailed", nil, [NSBundle mainBundle], @"Couldn’t check for AI model updates. Please try again later.", @"Alert shown when checking for AI model updates fails");
            break;
        case AIModelCatalogUpdateOutcomeDisabled:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateDisabled", nil, [NSBundle mainBundle], @"AI model updates are turned off in Advanced Settings (the update URL is empty).", @"Alert shown when AI model updates are disabled");
            break;
        case AIModelCatalogUpdateOutcomeNotEnabled:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateNotEnabled", nil, [NSBundle mainBundle], @"Turn on AI features before checking for model updates.", @"Alert shown when AI is not enabled but the user checks for model updates");
            break;
        case AIModelCatalogUpdateOutcomeBusy:
            title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ModelUpdateBusy", nil, [NSBundle mainBundle], @"A check for AI model updates is already in progress.", @"Alert shown when an AI model update check is already running");
            break;
        case AIModelCatalogUpdateOutcomeDeclined:
            // The user just dismissed or declined the consent modal; a second
            // alert would be redundant.
            return;
    }
    [iTermWarning showWarningWithTitle:title
                               actions:@[ iTermLocalizedOK() ]
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                                window:self.view.window];
}

// Probe the local Ollama server with a blocking sheet: an indeterminate spinner
// while /api/tags is fetched (which also seeds the model cache), then dismiss on
// success or surface an error if the server can't be reached. A Cancel button
// lets the user bail out of a hung server. Interactive-only (see the caller).
//
// priorDefault is the default-model selection in effect BEFORE the caller switched
// to the Ollama vendor. If the probe fails or the user cancels, it is restored so
// the default is never left on an Ollama vendor whose models never loaded (which
// would resolve new chats to the "discovering models…" placeholder).
- (void)probeOllamaServerWithBlockingUIRestoringDefault:(NSDictionary *)priorDefault {
    NSWindow *window = self.view.window;
    if (!window) {
        // No window to host the sheet: we can't probe or report, so don't leave the
        // default switched to an unverified Ollama vendor.
        [self restoreDefaultAIModelSnapshot:priorDefault];
        return;
    }
    NSString *endpoint = [iTermLLMMetadata defaultOllamaEndpoint];

    NSAlert *probe = [[NSAlert alloc] init];
    probe.messageText = NSLocalizedStringWithDefaultValue(@"AISettings.ContactingOllamaTitle", nil, [NSBundle mainBundle], @"Contacting Ollama…", @"Progress alert title while contacting the local Ollama server");
    probe.informativeText = NSLocalizedStringWithDefaultValue(@"AISettings.ContactingOllamaBody", nil, [NSBundle mainBundle], @"Fetching the models installed on your local Ollama server.", @"Progress alert body while contacting the local Ollama server");
    NSProgressIndicator *spinner =
        [[NSProgressIndicator alloc] initWithFrame:NSMakeRect(0, 0, 320, 20)];
    spinner.style = NSProgressIndicatorStyleBar;
    spinner.indeterminate = YES;
    [spinner startAnimation:nil];
    probe.accessoryView = spinner;
    [probe addButtonWithTitle:NSLocalizedStringWithDefaultValue(@"General.Cancel", nil, [NSBundle mainBundle], @"Cancel", @"Cancel button")];

    // resultFailed is filled in by the fetch completion before it ends the sheet
    // with NSModalResponseContinue; a Cancel click ends it with a different code.
    __block BOOL resultFailed = NO;
    __weak __typeof(self) weakSelf = self;
    [probe beginSheetModalForWindow:window completionHandler:^(NSModalResponse response) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (response != NSModalResponseContinue) {
            // User cancelled the probe: roll back to the prior default rather than
            // stranding it on an Ollama vendor whose models never loaded.
            [strongSelf restoreDefaultAIModelSnapshot:priorDefault];
            return;
        }
        if (!resultFailed) {
            return;  // success: the populated model picker is the feedback
        }
        if (!strongSelf) {
            return;
        }
        // Probe failed (server down/unreachable): roll back and tell the user.
        [strongSelf restoreDefaultAIModelSnapshot:priorDefault];
        iTermGeneralPreferencesShowSheet(NSLocalizedStringWithDefaultValue(@"AISettings.CouldNotReachOllamaTitle", nil, [NSBundle mainBundle], @"Could Not Reach Ollama", @"Alert title shown when the local Ollama server can't be reached"),
                                         [NSString stringWithFormat:
                                             NSLocalizedStringWithDefaultValue(@"AISettings.CouldNotReachOllamaBody", nil, [NSBundle mainBundle], @"Could not reach the Ollama server at %@. Make sure Ollama is running, then try again.", @"Alert body shown when the local Ollama server can't be reached; %@ is the server endpoint URL"),
                                             endpoint],
                                         strongSelf.view.window);
    }];

    [iTermOllamaModelCache.shared refreshEndpoint:endpoint
                                          headers:@[]
                                            force:YES
                                       completion:^(NSInteger count, BOOL failed) {
        resultFailed = failed;
        [window endSheet:probe.window returnCode:NSModalResponseContinue];
    }];
}

- (IBAction)defaultAIModelPopupDidChange:(id)sender {
    // Snapshot the current default BEFORE committing, so an Ollama probe that fails
    // or is cancelled below can roll back instead of stranding the default on a
    // vendor whose models never loaded.
    NSDictionary *priorDefault = [self currentDefaultAIModelSnapshot];
    NSNumber *committedVendor = [self commitSelectedDefaultAIModel];
    // Interactively picking the Ollama vendor probes the local server now with a
    // blocking sheet, so the user gets immediate feedback and a slow/hung server is
    // obvious. Only here in the popup action, never for a programmatic pref change
    // or a prefs load (those also commit the default but do not run this).
    if (committedVendor && (iTermAIVendor)committedVendor.unsignedIntegerValue == iTermAIVendorLlama) {
        [self probeOllamaServerWithBlockingUIRestoringDefault:priorDefault];
    }
}

// Applies the currently-selected default-model popup item to the prefs. Returns the
// committed provider vendor (boxed) when a built-in vendor was selected, or nil for
// a manual model / no match. Factored out of the IBAction so the popup-rebuild
// fallback can re-commit its own selection without re-running the interactive probe.
- (NSNumber *)commitSelectedDefaultAIModel {
    NSString *identifier = _aiVendor.selectedItem.representedObject;
    NSNumber *providerNumber = [self providerFromDefaultAIModelIdentifier:identifier];
    if (providerNumber) {
        [self selectProviderAsDefaultForNewChats:(iTermAIVendor)providerNumber.unsignedIntegerValue];
        return providerNumber;
    }

    // The popup's manual items are the RESOLVED models, so apply by model. This
    // must come before the config-by-name lookup: a dynamic entry whose discovered
    // tag collides (so its display name is qualified with the server) can equal a
    // dynamic config's URL-scoped label, and selectManualConfigurationAsDefaultForNewChats:
    // silently no-ops for a dynamic config - which would leave the recommended
    // Ollama vendor as the default (and its Regular/Budget pickers visible).
    NSString *manualName = [self manualModelNameFromDefaultAIModelIdentifier:identifier];
    iTermAIModel *model = [self settingsManualModelNamed:manualName];
    if (model) {
        [self selectManualModelAsDefaultForNewChats:model];
        return nil;
    }
    NSDictionary *configuration =
        [self manualAIModelConfigurationNamed:manualName
                            inConfigurations:[self mutableManualAIModelConfigurations]];
    if (configuration) {
        [self selectManualConfigurationAsDefaultForNewChats:configuration];
        return nil;
    }

    [self reloadDefaultAIModelPopup];
    return nil;
}

// The persisted default-model selection (vendor tier + manual model name), captured
// so a failed/cancelled Ollama probe can restore exactly what was in effect.
- (NSDictionary *)currentDefaultAIModelSnapshot {
    return @{ @"useRecommended": @([self boolForKey:kPreferenceKeyUseRecommendedAIModel]),
              @"vendor": @([self unsignedIntegerForKey:kPreferenceKeyAIVendor]),
              @"model": [self stringForKey:kPreferenceKeyAIModel] ?: @"" };
}

- (void)restoreDefaultAIModelSnapshot:(NSDictionary *)snapshot {
    [self setBool:[snapshot[@"useRecommended"] boolValue] forKey:kPreferenceKeyUseRecommendedAIModel];
    [self setObject:snapshot[@"vendor"] forKey:kPreferenceKeyAIVendor];
    [self setObject:snapshot[@"model"] forKey:kPreferenceKeyAIModel];
    [self updateAIAfterDefaultModelChange];
}

- (void)updateCoarseAIModelSettingsEnabled {
    const BOOL allowed = _pluginOK && [iTermAITermGatekeeper allowed];
    // The button title lives in the XIB; here we only toggle enabled state.
    _manualAIConfiguration.enabled = allowed;
    _aiVendor.enabled = allowed;
    [self reloadDefaultAIModelPopup];
}

- (void)updateAIModelFromVendor {
    iTermAIModel *model = [iTermAIModel modelFromSettings];
    // Never persist the transient Ollama "discovering models…" placeholder into
    // the model pref: it is a UI stand-in for the window before /api/tags lands,
    // not a real model name, and leaking it here would surface it later (e.g. as
    // the prefilled name when adding a new manual model).
    if (model && ![model.name isEqualToString:iTermLLMMetadata.pendingOllamaModelName]) {
        [self setString:model.name forKey:kPreferenceKeyAIModel];
    }
}

- (void)aiModelDidChange {
    NSString *model = [self stringForKey:kPreferenceKeyAIModel];
    // Ignore it if it doesn't change because this is called when the view is closed.
    if (!model || [model isEqualToString:_lastModel]) {
        return;
    }
    _lastModel = [self stringForKey:kPreferenceKeyAIModel];

    const iTermAIAPI api = [AIMetadata.instance apiForModel:model
                                                   fallback:[self unsignedIntegerForKey:kPreferenceKeyAITermAPI]];
    [self setObject:@(api) forKey:kPreferenceKeyAITermAPI];

    NSNumber *tokens = [AIMetadata.instance contextWindowTokensForModelName:model];
    if (tokens) {
        [self setObject:tokens forKey:kPreferenceKeyAITokenLimit];
    }
    NSNumber *responseTokens = [AIMetadata.instance responseTokenLimitForModelName:model];
    if (responseTokens) {
        [self setObject:responseTokens forKey:kPreferenceKeyAIResponseTokenLimit];
    }
    NSString *url = [AIMetadata.instance urlForModelName:model];
    if (url) {
        [self setObject:url forKey:kPreferenceKeyAITermURL];
    }
    if ([AIMetadata.instance modelHasDefaults:model]) {
        [self setBool:[AIMetadata.instance modelSupportsHostedCodeInterpreter:model]
               forKey:kPreferenceKeyAIFeatureHostedCodeInterpreter];
        [self setBool:[AIMetadata.instance modelSupportsHostedFileSearch:model]
               forKey:kPreferenceKeyAIFeatureHostedFileSearch];
        [self setBool:[AIMetadata.instance modelSupportsHostedWebSearch:model]
               forKey:kPreferenceKeyAIFeatureHostedWebSearch];
        [self setBool:[AIMetadata.instance modelSupportsFunctionCalling:model]
               forKey:kPreferenceKeyAIFeatureFunctionCalling];
        [self setBool:[AIMetadata.instance modelSupportsStreamingResponses:model]
               forKey:kPreferenceKeyAIFeatureStreamingResponses];
        [self setInteger:[AIMetadata.instance vectorStoreForModel:model]
                  forKey:kPreferenceKeyAIVectorStore];
    }
}

- (void)validatePlugin {
    DLog(@"validatePlugin");
    _pluginStatus.stringValue = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.CheckingPluginStatus", nil, [NSBundle mainBundle], @"Checking plugin status…", @"Status shown while the AI plugin is being validated");
    __weak __typeof(self) weakSelf = self;
    [iTermAITermGatekeeper validatePlugin:^(NSString * _Nullable problem) {
        [weakSelf setPluginProblem:problem];
    }];
}

- (void)setPluginProblem:(NSString *)problem {
    DLog(@"problem=%@", problem);
    if (problem) {
        _pluginStatus.stringValue = problem;
        _installPluginButton.title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.InstallEllipsis", nil, [NSBundle mainBundle], @"Install…", @"Title of button that installs the AI plugin");
        _installPluginButton.action = @selector(installPlugin:);
        [_installPluginButton sizeToFit];
        _installPluginButton.enabled = [iTermAdvancedSettingsModel generativeAIAllowed];
        _pluginOK = NO;
        __weak __typeof(self) weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [weakSelf validatePlugin];
        });
    } else {
        _pluginStatus.stringValue = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.PluginInstalledWorking", nil, [NSBundle mainBundle], @"Plugin installed and working ✅", @"Status shown when the AI plugin is installed and working");
        _installPluginButton.title = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.RevealInFinder", nil, [NSBundle mainBundle], @"Reveal in Finder", @"Title of button that reveals the plugin in Finder");
        [_installPluginButton sizeToFit];
        _installPluginButton.action = @selector(revealPlugin:);
        _installPluginButton.enabled = YES;
        _pluginOK = YES;
    }
    [self updateAIEnabled];
}

- (NSArray<NSNumber *> *)aiAPIKeyProviderVendors {
    return @[
        @(iTermAIVendorOpenAI),
        @(iTermAIVendorAnthropic),
        @(iTermAIVendorGemini),
        @(iTermAIVendorDeepSeek),
        @(iTermAIVendorXAI)
    ];
}

- (NSString *)aiAPIKeyProviderNameForVendor:(iTermAIVendor)vendor {
    return iTermAIVendorProviderName(vendor);
}

- (void)updateAIEnabled {
    _enableAI.enabled = _pluginOK;

    const BOOL allowed = _pluginOK && [iTermAITermGatekeeper allowed];
    _openAIAPIKey.enabled = allowed;
    _aiPrompt.editable = allowed;
    _resetAIPrompt.enabled = allowed;
    _enableAI.enabled = [iTermAdvancedSettingsModel generativeAIAllowed];
    _aiSafetyCheck.enabled = allowed;
    _automaticallyUpdateAIModels.enabled = allowed;
    _updateAIModelsNowButton.enabled = allowed;

    [self updateCoarseAIModelSettingsEnabled];
}

// The API key that authorizes the default model is not obvious: it is the stored
// key for the model's vendor, and for a manual model that vendor is inferred from
// its API, URL, and name (see issue 12975). Spell it out under the model popup for
// every selection: which vendor's key authorizes it, and whether that key is set.
// The one exception is the Ollama vendor, which uses this space for its discovered
// Regular/Budget model pickers instead. (The manual model editor has its own hint.)
- (void)updateAIAPIKeyHint {
    if (!_mainAIAPIKeyHint) {
        return;
    }
    // Show/hide the Ollama Regular/Budget pickers (which overlap the hint) and, for
    // the Ollama vendor, suppress the hint below. Must run before the early return.
    [self updateLocalModelSettingsUI];
    // The Ollama vendor uses this space for the Regular/Budget model pickers, so
    // updateLocalModelSettingsUI already hid the hint; leave it hidden.
    if ([self selectedDefaultIsOllamaVendor]) {
        return;
    }
    // For every other selection (a built-in vendor OR a manual model) spell out
    // which key authorizes it, and whether that key is set, so the situation is
    // clear before starting a chat.
    const iTermAIVendor inferredVendor = [self vendorForSelectedDefaultAIModel];
    _mainAIAPIKeyHint.hidden = NO;
    // A manual model pointed at a local endpoint never receives the vendor
    // key, whatever vendor it classifies as, so this must not promise one.
    // Uses the same policy the request path and the model editor's own hint
    // use, so the two hints cannot contradict each other (issue 13021).
    NSString *modelURL = nil;
    iTermAIAPI modelAPI = iTermAIAPIChatCompletions;
    const BOOL isManual = [self selectedDefaultAIModelEndpoint:&modelURL api:&modelAPI];
    const BOOL withheld = isManual && [AITermControllerObjC modelWithholdsAPIKeyForLocalEndpointURL:modelURL
                                                                                               api:modelAPI];
    // Automatic also sends nothing to a host that isn't the vendor's own.
    const BOOL withheldFromHost = isManual && [AITermControllerObjC automaticWithholdsAPIKeyFromUnrecognizedHostURL:modelURL
                                                                                                             api:modelAPI
                                                                                                       keyVendor:inferredVendor];
    // A manual model may name its key explicitly (issue 13105).
    NSDictionary *configuration = nil;
    if (isManual) {
        NSString *identifier = _aiVendor.selectedItem.representedObject;
        configuration = [self manualAIModelConfigurationNamed:[self manualModelNameFromDefaultAIModelIdentifier:identifier]
                                             inConfigurations:[self mutableManualAIModelConfigurations]];
    }
    id storedCredential = configuration ? [iTermLLMMetadata effectiveCredentialStoredValueForConfiguration:configuration] : nil;
    const iTermAICredentialKind kind = [iTermAIModelCredential kindForStoredValue:storedCredential];
    // Whether the key is set comes from the in-memory cache ONLY. This runs every
    // time the pane renders or the model list refreshes, so reading the keychain
    // here made opening Settings prompt for keychain access, repeatedly. Until
    // the user forces a read (the Manage AI API Keys sheet, a chat) the presence
    // is unknown and the hint names the key without claiming it is missing.
    iTermAIKeyPresence presence = iTermAIKeyPresencePresent;
    iTermAIVendor vendor = inferredVendor;
    switch (kind) {
        case iTermAICredentialKindModelKey: {
            NSString *configurationID = configuration[kAIManualModelIDKey];
            if ([configurationID isKindOfClass:NSString.class]) {
                presence = [AITermControllerObjC cachedModelAPIKeyPresenceForConfigurationID:configurationID];
            } else {
                presence = iTermAIKeyPresenceAbsent;
            }
            break;
        }
        case iTermAICredentialKindVendorKey:
            vendor = [iTermAIModelCredential vendorForStoredValue:storedCredential];
            presence = [AITermControllerObjC cachedAPIKeyPresenceForVendor:vendor];
            break;
        case iTermAICredentialKindAutomatic:
            if (!withheld && !withheldFromHost) {
                presence = [AITermControllerObjC cachedAPIKeyPresenceForVendor:vendor];
            }
            break;
        case iTermAICredentialKindNone:
            break;
    }
    const BOOL reportMissingKey = (presence != iTermAIKeyPresenceUnknown);
    const BOOL keyIsSet = (presence == iTermAIKeyPresencePresent);
    _mainAIAPIKeyHint.stringValue = iTermAIKeyHint(kind, vendor, withheld, withheldFromHost, reportMissingKey, keyIsSet);
    // This label has room for two wrapped lines in the xib, which every
    // shipped translation fits (QA finding F-140). Should a future one need
    // more, truncate the second line visibly rather than clipping mid-glyph,
    // and keep the whole sentence reachable on hover.
    _mainAIAPIKeyHint.usesSingleLineMode = NO;
    _mainAIAPIKeyHint.lineBreakMode = NSLineBreakByWordWrapping;
    _mainAIAPIKeyHint.cell.truncatesLastVisibleLine = YES;
    _mainAIAPIKeyHint.maximumNumberOfLines = 2;
    _mainAIAPIKeyHint.toolTip = _mainAIAPIKeyHint.stringValue;
}

// The vendor whose stored key authorizes the model currently selected in the
// default-model popup. Mirrors the routing in defaultAIModelPopupDidChange: so
// the hint agrees with what actually gets used.
- (iTermAIVendor)vendorForSelectedDefaultAIModel {
    NSString *identifier = _aiVendor.selectedItem.representedObject;
    NSNumber *providerNumber = [self providerFromDefaultAIModelIdentifier:identifier];
    if (providerNumber) {
        return (iTermAIVendor)providerNumber.unsignedIntegerValue;
    }
    // Model-first, matching defaultAIModelPopupDidChange:'s routing.
    NSString *manualName = [self manualModelNameFromDefaultAIModelIdentifier:identifier];
    iTermAIModel *model = [self settingsManualModelNamed:manualName];
    if (model) {
        return [iTermLLMMetadata vendorForManualModelWithAPI:model.api url:model.url modelName:model.name];
    }
    NSDictionary *configuration =
        [self manualAIModelConfigurationNamed:manualName
                             inConfigurations:[self mutableManualAIModelConfigurations]];
    if (configuration) {
        return [self providerForManualAIModelConfiguration:configuration];
    }
    return (iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor];
}

// The endpoint of the model currently selected in the default-model popup, when
// that model is a manual entry. Only manual models carry a URL the user chose,
// so only they can be local; a built-in vendor model always uses
// that vendor's own https endpoint and never changes the key policy, so it
// returns NO. Mirrors the lookup order in vendorForSelectedDefaultAIModel.
- (BOOL)selectedDefaultAIModelEndpoint:(out NSString **)urlOut
                                   api:(out iTermAIAPI *)apiOut {
    NSString *identifier = _aiVendor.selectedItem.representedObject;
    if ([self providerFromDefaultAIModelIdentifier:identifier]) {
        return NO;
    }
    NSString *manualName = [self manualModelNameFromDefaultAIModelIdentifier:identifier];
    iTermAIModel *model = [self settingsManualModelNamed:manualName];
    if (model) {
        *urlOut = model.url ?: @"";
        *apiOut = model.api;
        return YES;
    }
    NSDictionary *configuration =
        [self manualAIModelConfigurationNamed:manualName
                             inConfigurations:[self mutableManualAIModelConfigurations]];
    if (configuration) {
        *urlOut = configuration[kAIManualModelURLKey] ?: @"";
        *apiOut = (iTermAIAPI)[self manualAIModelConfiguration:configuration
                                                 integerForKey:kAIManualModelAPIKey
                                                      fallback:iTermAIAPIChatCompletions];
        return YES;
    }
    return NO;
}

- (BOOL)modelSupportsModernAPI {
    NSURL *url = [NSURL URLWithString:[self stringForKey:kPreferenceKeyAITermURL]];
    return [iTermLLMMetadata hostIsOpenAIAPIForURL:url];
}

- (void)customScriptsFolderDidChange {
    _customScriptsFolderDidChange = YES;
}

- (void)postCustomScriptsFolderDidChangeNotificationIfNeeded {
    if (_customScriptsFolderDidChange) {
        _customScriptsFolderDidChange = NO;
        [[NSNotificationCenter defaultCenter] postNotificationName:iTermScriptsFolderDidChange object:nil];
    }
}

- (void)windowWillClose {
    [self postCustomScriptsFolderDidChangeNotificationIfNeeded];
}

- (void)willDeselectTab {
    [self postCustomScriptsFolderDidChangeNotificationIfNeeded];
}

- (void)updateAIPromptWarning {
    NSString *variableName = nil;
    NSString *explanation = nil;
    NSString *key = [self keyForCurrentlySelectedAIPromptGetting:&variableName
                                             variableExplanation:&explanation];
    NSString *requiredVariable =
        variableName ? [NSString stringWithFormat:@"\\(ai.%@)", variableName] : nil;
    if (requiredVariable && ![[self stringForKey:key] containsString:requiredVariable]) {
        _aiPromptWarning.toolTip =
            [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.PromptMustContain", nil, [NSBundle mainBundle], @"The prompt must contain the substring %1$@. %2$@", @"Tooltip warning that a prompt is missing a required variable; first %@ is the variable, second is an explanation"),
             requiredVariable, explanation];
        _aiPromptWarning.alphaValue = 1.0;
    } else {
        // Clear the tooltip as well as fading: alpha 0 doesn't remove
        // the view from hit-testing, so a stale tooltip would still
        // answer hover/click on the invisible warning.
        _aiPromptWarning.toolTip = nil;
        _aiPromptWarning.alphaValue = 0.0;
    }
}

- (NSString *)alwaysOpenLegend {
    if ([iTermScriptsMenuController autoLaunchFolderExists]) {
        return NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AlwaysOpenAutoLaunch", nil, [NSBundle mainBundle], @"The presence of auto-launch scripts disables opening a window at startup.", @"Explains why opening a window at startup is disabled");
    }
    if ([[[iTermHotKeyController sharedInstance] profileHotKeys] count] > 0) {
        return NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AlwaysOpenHotkey", nil, [NSBundle mainBundle], @"The existence of hotkey windows disables opening a window at startup.", @"Explains why opening a window at startup is disabled");
    }
    if ([[[iTermBuriedSessions sharedInstance] buriedSessions] count] > 0) {
        return NSLocalizedStringWithDefaultValue(@"GeneralPrefs.AlwaysOpenBuried", nil, [NSBundle mainBundle], @"The existence of buried sessions disables opening a window at startup.", @"Explains why opening a window at startup is disabled");
    }
    return nil;
}

- (void)updateAlwaysOpenLegend {
    NSString *legend = [self alwaysOpenLegend];
    if (!legend) {
        _alwaysOpenLegend.hidden = YES;
        return;
    }
    _alwaysOpenLegend.stringValue = legend;
    _alwaysOpenLegend.hidden = NO;
}

- (void)updateAPIEnabledState {
    _enableAPI.state = [self boolForKey:kPreferenceKeyEnableAPIServer];
    [_apiPermission selectItemWithTag:[iTermAPIHelper requireApplescriptAuth] ? 0 : 1];
    [self updateEnabledState];
}

- (BOOL)shouldEnableAlwaysOpenWindowAtStartup {
    if ([self boolForKey:kPreferenceKeyOpenArrangementAtStartup]) {
        return NO;
    }
    if ([self boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]) {
        return NO;
    }
    return YES;
}

- (void)updateEnabledState {
    [super updateEnabledState];
    [_apiPermission selectItemWithTag:[iTermAPIHelper requireApplescriptAuth] ? 0 : 1];
    _evenIfThereAreNoWindows.enabled = [self boolForKey:kPreferenceKeyPromptOnQuit];
    const BOOL useSystemWindowRestoration = (![self boolForKey:kPreferenceKeyOpenArrangementAtStartup] &&
                                             ![self boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]);
    const BOOL systemRestorationEnabled = [[iTermUserDefaults userDefaults] boolForKey:@"NSQuitAlwaysKeepsWindows"];
    _warningButton.hidden = (!useSystemWindowRestoration || systemRestorationEnabled);
    _alwaysOpenWindowAtStartup.enabled = [self shouldEnableAlwaysOpenWindowAtStartup];
    _restoreWindowsToSameSpaces.enabled = systemRestorationEnabled && useSystemWindowRestoration;
}

- (void)updateAdvancedGPUEnabled {
    _advancedGPU.enabled = [self boolForKey:kPreferenceKeyUseMetal];
}

- (BOOL)enableAPISettingDidChange {
    const BOOL result = [self reallyEnableAPISettingDidChange];
    [self updateEnabledState];
    return result;
}

- (BOOL)reallyEnableAPISettingDidChange {
    const BOOL enabled = _enableAPI.state == NSControlStateValueOn;
    if (enabled) {
        // Prompt the user. If they agree, or have permanently agreed, set the user default to YES.
        if ([iTermAPIHelper confirmShouldStartServerAndUpdateUserDefaultsForced:YES]) {
            [iTermAPIHelper sharedInstance];
        } else {
            return NO;
            
        }
    } else {
        [iTermAPIHelper setEnabled:NO];
    }
    if (enabled && ![iTermAPIHelper isEnabled]) {
        _enableAPI.state = NSControlStateValueOff;
        return NO;
    }
    return YES;
}

// The slider shows how many sessions may process output at once. The preference stores 0 for
// automatic, which the checkbox controls; the slider then shows the automatic number, disabled.
- (void)defineMaximumConcurrentTokenExecutionsControls {
    const NSInteger minimum = iTermExecutionPermits.minimumCapacity;
    const NSInteger maximum = iTermExecutionPermits.maximumCapacity;
    _maximumConcurrentTokenExecutions.minValue = minimum;
    _maximumConcurrentTokenExecutions.maxValue = maximum;
    _maximumConcurrentTokenExecutions.numberOfTickMarks = maximum - minimum + 1;
    _maximumConcurrentTokenExecutions.allowsTickMarkValuesOnly = YES;
    [[iTermSlider castFrom:_maximumConcurrentTokenExecutions.superview] sliderRangeDidChange];

    BOOL (^limitApplies)(void) = ^BOOL{
        // With the old implementation every session shares one thread, so the limit does nothing.
        // An advanced setting can also turn it off.
        return [TaskNotifier usesTaskIOMonitors] && iTermExecutionPermits.limitEnabled;
    };

    PreferenceInfo *sliderInfo = [self defineControl:_maximumConcurrentTokenExecutions
                                                 key:kPreferenceKeyMaximumConcurrentTokenExecutions
                                         displayName:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.MaximumConcurrentTokenExecutions", nil, [NSBundle mainBundle], @"Sessions processing output at once", @"Search index name for the setting that limits how many sessions process terminal output at the same time")
                                                type:kPreferenceInfoTypeSlider];
    sliderInfo.syntheticGetter = ^id{
        const NSInteger configured = [iTermPreferences integerForKey:kPreferenceKeyMaximumConcurrentTokenExecutions];
        // A value saved on a computer with more cores shows as the most this one allows.
        return @(configured == 0 ? iTermExecutionPermits.automaticCapacity : [iTermExecutionPermits clampedCapacity:configured]);
    };
    sliderInfo.syntheticSetter = ^(NSNumber *newValue) {
        [iTermPreferences setInteger:[iTermExecutionPermits clampedCapacity:lround(newValue.doubleValue)]
                              forKey:kPreferenceKeyMaximumConcurrentTokenExecutions];
    };
    sliderInfo.shouldBeEnabled = ^BOOL{
        return limitApplies() &&
            [iTermPreferences integerForKey:kPreferenceKeyMaximumConcurrentTokenExecutions] != 0;
    };
    sliderInfo.observer = ^{
        [iTermExecutionPermits capacityPreferenceDidChange];
    };

    __weak __typeof(self) weakSelf = self;
    PreferenceInfo *automaticInfo = [self defineControl:_maximumConcurrentTokenExecutionsAutomatic
                                                    key:kPreferenceKeyMaximumConcurrentTokenExecutionsAutomatic
                                            relatedView:nil
                                                   type:kPreferenceInfoTypeCheckbox];
    automaticInfo.syntheticGetter = ^id{
        return @([iTermPreferences integerForKey:kPreferenceKeyMaximumConcurrentTokenExecutions] == 0);
    };
    automaticInfo.syntheticSetter = ^(NSNumber *newValue) {
        // Turning automatic off starts from the number it was using.
        [iTermPreferences setInteger:newValue.boolValue ? 0 : iTermExecutionPermits.automaticCapacity
                              forKey:kPreferenceKeyMaximumConcurrentTokenExecutions];
    };
    automaticInfo.shouldBeEnabled = limitApplies;
    automaticInfo.observer = ^{
        [iTermExecutionPermits capacityPreferenceDidChange];
        [weakSelf updateValueForInfo:sliderInfo];
        [weakSelf updateEnabledStateForInfo:sliderInfo];
    };
}

#pragma mark - Actions

- (IBAction)selectedPromptDidChange:(id)sender {
    NSString *string = [self stringForKey:kPreferenceKeyAIPromptPlaceholder];
    [_aiPrompt.textStorage setAttributedString:[NSAttributedString attributedStringWithString:string
                                                                                   attributes:_aiPrompt.typingAttributes]];
    [self updateAIPromptWarning];
}

- (IBAction)changeAPIKey:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ManageAIAPIKeys", nil, [NSBundle mainBundle], @"Manage AI API Keys", @"Title for the AI API keys management UI");
    alert.informativeText = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.KeysStoredInKeychain", nil, [NSBundle mainBundle], @"Keys are stored securely in the macOS Keychain.", @"Explanation that API keys are stored in the Keychain");
    [alert addButtonWithTitle:iTermLocalizedOK()];
    [alert addButtonWithTitle:iTermLocalizedCancel()];

    NSArray<NSNumber *> *vendors = [self aiAPIKeyProviderVendors];
    const CGFloat width = 620;
    const CGFloat rowHeight = 36;
    const CGFloat topPadding = 10;
    const CGFloat bottomPadding = 10;
    const CGFloat labelWidth = 90;
    const CGFloat fieldX = labelWidth + 14;
    const CGFloat fieldWidth = width - fieldX;
    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0,
                                                                0,
                                                                width,
                                                                topPadding + bottomPadding +
                                                                rowHeight * vendors.count)];
    _aiAPIKeySheetFields = [NSMutableArray array];
    // The value each field was prefilled with, so OK only rewrites keys the
    // user actually changed. Without this, a field that prefilled blank because
    // the keychain read failed (locked/denied/prompt dismissed) would, on OK,
    // overwrite the still-good stored key with an empty string.
    NSMutableArray<NSString *> *initialFieldValues = [NSMutableArray array];

    for (NSInteger i = 0; i < vendors.count; i++) {
        iTermAIVendor vendor = (iTermAIVendor)vendors[i].unsignedIntegerValue;
        NSString *name = [self aiAPIKeyProviderNameForVendor:vendor];
        CGFloat y = bottomPadding + rowHeight * (vendors.count - 1 - i);

        NSTextField *label = [NSTextField labelWithString:name];
        label.frame = NSMakeRect(0, y + 5, labelWidth, 22);
        label.alignment = NSTextAlignmentRight;
        [accessory addSubview:label];

        NSSecureTextField *field =
            [[NSSecureTextField alloc] initWithFrame:NSMakeRect(fieldX, y + 2, fieldWidth, 24)];
        field.usesSingleLineMode = YES;
        field.editable = YES;
        field.selectable = YES;
        field.placeholderString = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.APIKeyPlaceholder", nil, [NSBundle mainBundle], @"%@ API key", @"Placeholder for an API key field; %@ is the provider name"), name];
        field.stringValue = [AITermControllerObjC apiKeyForVendor:vendor] ?: @"";
        [accessory addSubview:field];
        [_aiAPIKeySheetFields addObject:field];
        [initialFieldValues addObject:field.stringValue];
    }

    alert.accessoryView = accessory;
    [alert layout];
    if (_aiAPIKeySheetFields.count > 0) {
        [[alert window] makeFirstResponder:_aiAPIKeySheetFields[0]];
    }

    [NSApp activateIgnoringOtherApps:YES];
    [alert beginSheetModalForWindow:self.view.window completionHandler:^(NSModalResponse returnCode) {
        switch (returnCode) {
            case NSAlertFirstButtonReturn: {
                for (NSInteger i = 0; i < vendors.count && i < self->_aiAPIKeySheetFields.count; i++) {
                    NSString *newValue = self->_aiAPIKeySheetFields[i].stringValue ?: @"";
                    NSString *initialValue = i < initialFieldValues.count ? initialFieldValues[i] : @"";
                    // Only write vendors the user actually changed. Leaving a
                    // field at its prefilled value (including a blank left blank
                    // because the keychain read failed) must not touch the key.
                    if ([newValue isEqualToString:initialValue]) {
                        continue;
                    }
                    iTermAIVendor vendor = (iTermAIVendor)vendors[i].unsignedIntegerValue;
                    [AITermControllerObjC setAPIKey:newValue forVendor:vendor];
                }
                break;
            }
            case NSAlertSecondButtonReturn: {
                break;
            }
        }
        self->_aiAPIKeySheetFields = nil;
        // Prefilling the fields read the keys, so the cache the hint relies on
        // is now warm (and OK may have changed a key). Cancel included.
        [self updateAIAPIKeyHint];
    }];
}

#pragma mark - NSTextFieldDelegate

- (void)controlTextDidEndEditing:(NSNotification *)notification {
    [super controlTextDidEndEditing:notification];
}

- (BOOL)manualAIModelConfiguration:(NSDictionary *)configuration boolForKey:(NSString *)key {
    id value = configuration[key];
    if ([value respondsToSelector:@selector(boolValue)]) {
        return [value boolValue];
    }
    return NO;
}

- (NSInteger)manualAIModelConfiguration:(NSDictionary *)configuration
                          integerForKey:(NSString *)key
                               fallback:(NSInteger)fallback {
    id value = configuration[key];
    if ([value respondsToSelector:@selector(integerValue)]) {
        return [value integerValue];
    }
    return fallback;
}

- (NSDictionary *)legacyManualAIModelConfiguration {
    NSString *url = [self stringForKey:kPreferenceKeyAITermURL];
    if (url.length == 0) {
        return nil;
    }
    return @{
        kAIManualModelIDKey: NSUUID.UUID.UUIDString,
        kAIManualModelNameKey: [self stringForKey:kPreferenceKeyAIModel] ?: @"gpt-4o-mini",
        kAIManualModelURLKey: url,
        kAIManualModelAPIKey: @([self unsignedIntegerForKey:kPreferenceKeyAITermAPI]),
        kAIManualModelContextWindowTokensKey: @([self integerForKey:kPreferenceKeyAITokenLimit]),
        kAIManualModelMaxResponseTokensKey: @([self integerForKey:kPreferenceKeyAIResponseTokenLimit]),
        kAIManualModelHostedCodeInterpreterKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedCodeInterpreter]),
        kAIManualModelHostedFileSearchKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedFileSearch]),
        kAIManualModelHostedWebSearchKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedWebSearch]),
        kAIManualModelFunctionCallingKey: @([self boolForKey:kPreferenceKeyAIFeatureFunctionCalling]),
        kAIManualModelStreamingKey: @([self boolForKey:kPreferenceKeyAIFeatureStreamingResponses]),
        kAIManualModelVectorStoreKey: @([self integerForKey:kPreferenceKeyAIVectorStore]),
        // The legacy model sends the former global headers. Saving this
        // configuration retires them, so they must come along.
        kAIManualModelCustomHeadersKey: [iTermMigrationHelper legacyGlobalCustomHeaders]
    };
}

- (NSDictionary *)defaultManualAIModelConfiguration {
    const NSInteger savedContextTokens = [self integerForKey:kPreferenceKeyAITokenLimit];
    const NSInteger savedResponseTokens = [self integerForKey:kPreferenceKeyAIResponseTokenLimit];
    const NSInteger contextTokens = savedContextTokens > 0 ? savedContextTokens : 8192;
    const NSInteger responseTokens = savedResponseTokens > 0 ? savedResponseTokens : 8192;
    // Seed the name from the current model, but never with the transient Ollama
    // "discovering models…" placeholder (it is not a real model name and may have
    // leaked into the pref from an earlier build).
    NSString *seedName = [self stringForKey:kPreferenceKeyAIModel];
    if (seedName.length == 0 || [seedName isEqualToString:iTermLLMMetadata.pendingOllamaModelName]) {
        seedName = @"gpt-4o-mini";
    }
    return @{
        kAIManualModelIDKey: NSUUID.UUID.UUIDString,
        kAIManualModelNameKey: seedName,
        kAIManualModelURLKey: [self stringForKey:kPreferenceKeyAITermURL] ?: @"",
        kAIManualModelAPIKey: @([self unsignedIntegerForKey:kPreferenceKeyAITermAPI]),
        kAIManualModelContextWindowTokensKey: @(contextTokens),
        kAIManualModelMaxResponseTokensKey: @(responseTokens),
        kAIManualModelHostedCodeInterpreterKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedCodeInterpreter]),
        kAIManualModelHostedFileSearchKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedFileSearch]),
        kAIManualModelHostedWebSearchKey: @([self boolForKey:kPreferenceKeyAIFeatureHostedWebSearch]),
        kAIManualModelFunctionCallingKey: @([self boolForKey:kPreferenceKeyAIFeatureFunctionCalling]),
        kAIManualModelStreamingKey: @([self boolForKey:kPreferenceKeyAIFeatureStreamingResponses]),
        kAIManualModelVectorStoreKey: @([self integerForKey:kPreferenceKeyAIVectorStore]),
        // A new model, so not one an older build saved (see
        // kAIManualModelCredentialKey).
        kAIManualModelCredentialKey: [iTermAIModelCredential storedValueForKind:iTermAICredentialKindAutomatic
                                                                         vendor:iTermAIVendorOpenAI]
    };
}

- (NSMutableArray<NSMutableDictionary *> *)mutableManualAIModelConfigurations {
    // Copy the former global headers into the models first. The editor saves
    // an empty header list for a model with none, which the migration treats
    // as the user's choice.
    [iTermMigrationHelper migrateCustomHeadersToPerModelIfNeeded];
    NSMutableArray<NSMutableDictionary *> *result = [NSMutableArray array];
    id raw = [iTermPreferences objectForKey:kPreferenceKeyAIManualModelConfigurations];
    if ([raw isKindOfClass:NSArray.class]) {
        for (id entry in (NSArray *)raw) {
            if (![entry isKindOfClass:NSDictionary.class]) {
                continue;
            }
            NSDictionary *dict = (NSDictionary *)entry;
            // Drop entries whose required fields are not strings. This pref is
            // non-NoSync (it can round-trip through synced/Dropbox prefs or be
            // hand-edited), so a name/url that decodes as an NSNumber would
            // later crash the paths that call -isEqualToString: on it.
            if (![dict[kAIManualModelNameKey] isKindOfClass:NSString.class] ||
                ![dict[kAIManualModelURLKey] isKindOfClass:NSString.class]) {
                continue;
            }
            [result addObject:[entry mutableCopy]];
        }
    }
    if (result.count == 0 && ![self boolForKey:kPreferenceKeyUseRecommendedAIModel]) {
        NSDictionary *legacy = [self legacyManualAIModelConfiguration];
        if (legacy) {
            [result addObject:[legacy mutableCopy]];
        }
    }
    return result;
}

- (void)saveManualAIModelConfigurations:(NSArray<NSDictionary *> *)configurations {
    NSMutableArray<NSDictionary *> *clean = [NSMutableArray array];
    for (NSDictionary *configuration in configurations) {
        NSString *name = configuration[kAIManualModelNameKey];
        NSString *url = configuration[kAIManualModelURLKey];
        if (![name isKindOfClass:NSString.class] || name.length == 0 ||
            ![url isKindOfClass:NSString.class] || url.length == 0) {
            continue;
        }
        [clean addObject:[configuration copy]];
    }
    [iTermPreferences setObject:clean forKey:kPreferenceKeyAIManualModelConfigurations];
    // The models now carry their own headers. Retire the legacy global list so
    // another Mac sharing these prefs does not copy it back into them.
    [iTermMigrationHelper retireLegacyGlobalCustomHeadersIfModelsAreConfigured];
}

- (void)clearLegacyManualAIModelConfiguration {
    [self setString:@"gpt-4o-mini" forKey:kPreferenceKeyAIModel];
    [self setString:@"" forKey:kPreferenceKeyAITermURL];
}

- (void)applyManualAIModelConfigurationToDefaults:(NSDictionary *)configuration {
    if (!configuration) {
        [self clearLegacyManualAIModelConfiguration];
        return;
    }
    [self setString:configuration[kAIManualModelNameKey] ?: @"gpt-4o-mini"
             forKey:kPreferenceKeyAIModel];
    [self setString:configuration[kAIManualModelURLKey] ?: @""
             forKey:kPreferenceKeyAITermURL];
    [self setObject:@([self manualAIModelConfiguration:configuration
                                         integerForKey:kAIManualModelAPIKey
                                              fallback:iTermAIAPIChatCompletions])
             forKey:kPreferenceKeyAITermAPI];
    [self setInteger:[self manualAIModelConfiguration:configuration
                                       integerForKey:kAIManualModelContextWindowTokensKey
                                            fallback:8192]
              forKey:kPreferenceKeyAITokenLimit];
    [self setInteger:[self manualAIModelConfiguration:configuration
                                       integerForKey:kAIManualModelMaxResponseTokensKey
                                            fallback:8192]
              forKey:kPreferenceKeyAIResponseTokenLimit];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelHostedCodeInterpreterKey]
           forKey:kPreferenceKeyAIFeatureHostedCodeInterpreter];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelHostedFileSearchKey]
           forKey:kPreferenceKeyAIFeatureHostedFileSearch];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelHostedWebSearchKey]
           forKey:kPreferenceKeyAIFeatureHostedWebSearch];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelFunctionCallingKey]
           forKey:kPreferenceKeyAIFeatureFunctionCalling];
    [self setBool:[self manualAIModelConfiguration:configuration boolForKey:kAIManualModelStreamingKey]
           forKey:kPreferenceKeyAIFeatureStreamingResponses];
    [self setInteger:[self manualAIModelConfiguration:configuration
                                       integerForKey:kAIManualModelVectorStoreKey
                                            fallback:0]
              forKey:kPreferenceKeyAIVectorStore];
    _lastModel = configuration[kAIManualModelNameKey];
}

- (NSString *)titleForAIAPI:(iTermAIAPI)api {
    return iTermTitleForAIAPI(api);
}

- (NSString *)manualAIModelTitle:(NSDictionary *)configuration {
    NSString *name = configuration[kAIManualModelNameKey] ?: NSLocalizedStringWithDefaultValue(@"AIManualModels.UntitledModel", nil, [NSBundle mainBundle], @"Untitled model", @"Placeholder name for a manual AI model with no name");
    NSString *url = configuration[kAIManualModelURLKey] ?: @"";
    iTermAIAPI api = (iTermAIAPI)[self manualAIModelConfiguration:configuration
                                                   integerForKey:kAIManualModelAPIKey
                                                        fallback:iTermAIAPIChatCompletions];
    if (url.length == 0) {
        return [NSString stringWithFormat:@"%@ — %@", name, [self titleForAIAPI:api]];
    }
    NSURL *parsedURL = [NSURL URLWithString:url];
    NSString *host = parsedURL.host ?: url;
    return [NSString stringWithFormat:@"%@ — %@ — %@", name, [self titleForAIAPI:api], host];
}

#pragma mark - iTermManualAIModelsPanelDelegate

- (void)manualModelsPanelDone:(iTermManualAIModelsPanelController *)panel {
    [self.view.window endSheet:panel.window returnCode:NSModalResponseOK];
}

- (void)manualModelsPanelAdd:(iTermManualAIModelsPanelController *)panel {
    [self presentManualModelEditorForPanel:panel base:nil isEditing:NO editingIndex:-1];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel editRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    [self presentManualModelEditorForPanel:panel
                                      base:panel.configurations[(NSUInteger)row]
                                 isEditing:YES
                              editingIndex:row];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel duplicateRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    NSMutableDictionary *copy = [panel.configurations[(NSUInteger)row] mutableCopy];
    copy[kAIManualModelKeySourceIDKey] = copy[kAIManualModelIDKey];
    copy[kAIManualModelIDKey] = NSUUID.UUID.UUIDString;
    copy[kAIManualModelNameKey] =
        [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"AIManualModels.CopySuffix", nil, [NSBundle mainBundle], @"%@ copy", @"Name given to a duplicated manual AI model; %@ is the original name"), copy[kAIManualModelNameKey] ?: NSLocalizedStringWithDefaultValue(@"AIManualModels.ManualModelDefault", nil, [NSBundle mainBundle], @"Manual model", @"Default name for a manual AI model with no name")];
    [self presentManualModelEditorForPanel:panel base:copy isEditing:NO editingIndex:-1];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel deleteRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    NSDictionary *deletedConfiguration = panel.configurations[(NSUInteger)row];
    NSString *deletedID = deletedConfiguration[kAIManualModelIDKey];
    if ([deletedID isKindOfClass:NSString.class] &&
        [iTermAIModelCredential kindForStoredValue:deletedConfiguration[kAIManualModelCredentialKey]] == iTermAICredentialKindModelKey) {
        [AITermControllerObjC setModelAPIKey:nil forConfigurationID:deletedID];
    }
    NSString *deletedName = deletedConfiguration[kAIManualModelNameKey];
    const BOOL deletingDefault = [deletedName isKindOfClass:NSString.class] &&
        [deletedName isEqualToString:[self currentDefaultManualModelName]];
    const BOOL deletingEconomy = [deletedName isKindOfClass:NSString.class] &&
        [deletedName isEqualToString:[self currentEconomyModelName]];
    [panel.configurations removeObjectAtIndex:(NSUInteger)row];
    const NSInteger nextIndex = MIN(row, (NSInteger)panel.configurations.count - 1);
    [self saveManualAIModelConfigurations:panel.configurations];
    if (deletingEconomy) {
        [self setCurrentEconomyModelName:nil];
    }
    if (deletingDefault) {
        [self fallbackAfterDeletingDefaultManualModel:panel.configurations selectedIndex:nextIndex];
    } else {
        [self reloadDefaultAIModelPopup];
        [self updateAIEnabled];
    }
    panel.defaultModelName = [self currentDefaultManualModelName];
    panel.economyModelName = [self currentEconomyModelName];
    [panel reloadSelectingIndex:nextIndex];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel setDefaultRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    [self saveManualAIModelConfigurations:panel.configurations];
    NSString *name = panel.configurations[(NSUInteger)row][kAIManualModelNameKey];
    const BOOL alreadyDefault = [name isKindOfClass:NSString.class] &&
        [name isEqualToString:[self currentDefaultManualModelName]];
    if (alreadyDefault) {
        // Toggle off: fall back to the provider's recommended model.
        [self selectProviderAsDefaultForNewChats:(iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor]];
    } else {
        // selectManualConfigurationAsDefaultForNewChats: drops the economy
        // designation if this row was the economy model (default and economy
        // are mutually exclusive).
        [self selectManualConfigurationAsDefaultForNewChats:panel.configurations[(NSUInteger)row]];
    }
    panel.defaultModelName = [self currentDefaultManualModelName];
    panel.economyModelName = [self currentEconomyModelName];
    [panel reloadSelectingIndex:row];
}

- (void)manualModelsPanel:(iTermManualAIModelsPanelController *)panel setEconomyRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)panel.configurations.count) {
        NSBeep();
        return;
    }
    [self saveManualAIModelConfigurations:panel.configurations];
    NSString *name = panel.configurations[(NSUInteger)row][kAIManualModelNameKey];
    if (![name isKindOfClass:NSString.class] || name.length == 0) {
        NSBeep();
        return;
    }
    const BOOL alreadyEconomy = [name isEqualToString:[self currentEconomyModelName]];
    if (alreadyEconomy) {
        // Toggle off.
        [self setCurrentEconomyModelName:nil];
    } else {
        // The economy model must be distinct from the default model. The leaf
        // toggle is disabled for the default row (see updateSegmentEnabled), so
        // this is just defense in depth: ignore the request rather than create
        // a model that is both.
        if ([name isEqualToString:[self currentDefaultManualModelName]]) {
            return;
        }
        [self setCurrentEconomyModelName:name];
    }
    panel.economyModelName = [self currentEconomyModelName];
    [panel reloadSelectingIndex:row];
}

// Presents the add/edit editor as a child sheet of the manager panel and, on
// save, mutates + persists the panel's configurations and reloads its table.
- (void)presentManualModelEditorForPanel:(iTermManualAIModelsPanelController *)panel
                                    base:(NSDictionary *)base
                               isEditing:(BOOL)isEditing
                            editingIndex:(NSInteger)editingIndex {
    NSDictionary *effectiveBase = base ?: [self defaultManualAIModelConfiguration];
    iTermManualAIModelEditorController *editor =
        [[iTermManualAIModelEditorController alloc] initWithConfiguration:effectiveBase
                                                               isEditing:isEditing];
    _manualModelEditor = editor;
    __weak __typeof(self) weakSelf = self;
    [editor beginSheetModalForWindow:panel.window
                         nameIsTaken:^BOOL(NSString *name) {
        for (NSInteger i = 0; i < (NSInteger)panel.configurations.count; i++) {
            if (i == editingIndex) {
                continue;
            }
            NSString *other = panel.configurations[(NSUInteger)i][kAIManualModelNameKey];
            if ([other isKindOfClass:NSString.class] && [other isEqualToString:name]) {
                return YES;
            }
        }
        return NO;
    }
                          completion:^(NSDictionary *result) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf->_manualModelEditor = nil;
        if (!result) {
            return;
        }
        NSInteger nextIndex;
        if (isEditing && editingIndex >= 0 && editingIndex < (NSInteger)panel.configurations.count) {
            NSString *oldName = panel.configurations[(NSUInteger)editingIndex][kAIManualModelNameKey];
            const BOOL editingDefault = [oldName isKindOfClass:NSString.class] &&
                [oldName isEqualToString:[strongSelf currentDefaultManualModelName]];
            // If the economy model was renamed, carry the designation to the new
            // name so the pointer doesn't dangle.
            const BOOL editingEconomy = [oldName isKindOfClass:NSString.class] &&
                [oldName isEqualToString:[strongSelf currentEconomyModelName]];
            panel.configurations[(NSUInteger)editingIndex] = [result mutableCopy];
            [strongSelf saveManualAIModelConfigurations:panel.configurations];
            if (editingEconomy) {
                NSString *newName = result[kAIManualModelNameKey];
                [strongSelf setCurrentEconomyModelName:[newName isKindOfClass:NSString.class] ? newName : nil];
            }
            if (editingDefault) {
                [strongSelf selectManualConfigurationAsDefaultForNewChats:result];
            } else {
                [strongSelf reloadDefaultAIModelPopup];
                [strongSelf updateAIEnabled];
            }
            nextIndex = editingIndex;
        } else {
            [panel.configurations addObject:[result mutableCopy]];
            nextIndex = (NSInteger)panel.configurations.count - 1;
            [strongSelf saveManualAIModelConfigurationsAndRefresh:panel.configurations];
        }
        panel.defaultModelName = [strongSelf currentDefaultManualModelName];
        panel.economyModelName = [strongSelf currentEconomyModelName];
        [panel reloadSelectingIndex:nextIndex];
    }];
}

- (void)saveManualAIModelConfigurationsAndRefresh:(NSArray<NSDictionary *> *)configurations {
    [self saveManualAIModelConfigurations:configurations];
    [self reloadDefaultAIModelPopup];
    [self updateAIEnabled];
}

- (void)fallbackAfterDeletingDefaultManualModel:(NSArray<NSDictionary *> *)configurations
                                  selectedIndex:(NSInteger)selectedIndex {
    if (selectedIndex >= 0 && selectedIndex < (NSInteger)configurations.count) {
        [self selectManualConfigurationAsDefaultForNewChats:configurations[(NSUInteger)selectedIndex]];
        return;
    }
    [self selectProviderAsDefaultForNewChats:(iTermAIVendor)[self unsignedIntegerForKey:kPreferenceKeyAIVendor]];
}

// Legacy single-model users (no saved configurations) get their former global
// custom headers through LLMMetadata.legacyManualModel(). Editing anything in the
// models panel materializes a configuration; the legacy model's configuration
// carries the headers over (see legacyManualAIModelConfiguration), but models
// added afterward start without them, so warn the affected users once.
- (void)warnAboutLegacyGlobalHeadersIfNeeded {
    NSUserDefaults *ud = [iTermUserDefaults userDefaults];
    if ([ud boolForKey:@"NoSyncAILegacyGlobalHeadersWarningShown"]) {
        return;
    }
    if (![iTermPreferences boolForKey:kPreferenceKeyAICustomHeadersEnabled]) {
        return;
    }
    id rawHeaders = [iTermPreferences objectForKey:kPreferenceKeyAICustomHeaders];
    if (![rawHeaders isKindOfClass:[NSArray class]] || [(NSArray *)rawHeaders count] == 0) {
        return;
    }
    id rawConfigs = [iTermPreferences objectForKey:kPreferenceKeyAIManualModelConfigurations];
    if ([rawConfigs isKindOfClass:[NSArray class]] && [(NSArray *)rawConfigs count] > 0) {
        return;  // Not on the legacy path; the migration handles configured models.
    }
    [ud setBool:YES forKey:@"NoSyncAILegacyGlobalHeadersWarningShown"];
    [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.LegacyHeadersText", nil, [NSBundle mainBundle], @"Your AI custom HTTP headers used to be a single global "
                                       @"setting. Your current model keeps them, but models you add "
                                       @"here start without them. Add the headers you need in each "
                                       @"new model’s “Custom headers” section.", @"Body of alert explaining custom headers moved to per-model settings")
                               actions:@[ iTermLocalizedOK() ]
                             accessory:nil
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                               heading:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.LegacyHeadersTitle", nil, [NSBundle mainBundle], @"Custom Headers Are Now Set Per Model", @"Title of alert explaining custom headers moved to per-model settings")
                                window:nil];
}

- (IBAction)showManualAIConfigurationPanel:(NSButton *)button {
    NSWindow *parent = self.view.window;
    if (parent == nil) {
        return;
    }
    [self warnAboutLegacyGlobalHeadersIfNeeded];
    iTermManualAIModelsPanelController *panel =
        [[iTermManualAIModelsPanelController alloc] initWithConfigurations:[self mutableManualAIModelConfigurations]
                                                          defaultModelName:[self currentDefaultManualModelName]
                                                          economyModelName:[self currentEconomyModelName]
                                                             selectedIndex:0];
    panel.delegate = self;
    _manualModelsPanel = panel;
    __weak __typeof(self) weakSelf = self;
    [parent beginSheet:panel.window completionHandler:^(NSModalResponse returnCode) {
        __strong __typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) {
            strongSelf->_manualModelsPanel = nil;
            // Rebuild the top-level default-model popup from the now-saved configs.
            // The per-action handlers already refresh it while the panel is open,
            // but this is a catch-all so no edit path can leave it showing a stale
            // manual-model list after the panel closes.
            [strongSelf reloadDefaultAIModelPopup];
            [strongSelf updateAIEnabled];
        }
    }];
}

- (IBAction)reloadPlugin:(id)sender {
    __weak __typeof(self) weakSelf = self;
    [iTermAITermGatekeeper reloadPlugin:^(void) {
        [weakSelf validatePlugin];
    }];
}

- (IBAction)installPlugin:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://iterm2.com/ai-plugin.html"]
                                       target:nil
                                configuration:[NSWorkspaceOpenConfiguration configuration]
                                        style:iTermOpenStyleTab
                                       upsell:NO
                                       window:self.view.window];
}

- (void)revealPlugin:(id)sender {
    NSURL *url = [[NSWorkspace sharedWorkspace] URLForApplicationWithBundleIdentifier:@"com.googlecode.iterm2.iTermAI"];
    if (!url) {
        NSBeep();
        return;
    }
    [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[url]];
}

- (IBAction)exportAllSettingsAndData:(id)sender {
    __weak __typeof(self) weakSelf = self;
    [iTerm2ImportExport exportAllWithWindow:self.view.window completion:^(NSString *message) {
        [weakSelf showMessage:message title:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ProblemExporting", nil, [NSBundle mainBundle], @"Problem Exporting", @"Title of alert shown when exporting settings fails")];
    }];
}

- (IBAction)importAllSettingsAndData:(id)sender {
    [self showMessage:[iTerm2ImportExport importAll] title:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ProblemImporting", nil, [NSBundle mainBundle], @"Problem Importing", @"Title of alert shown when importing settings fails")];
}

- (IBAction)eraseAllSettingsAndData:(id)sender {
    [self showMessage:[iTerm2ImportExport eraseAllWithWindow:self.view.window]
                title:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.ProblemErasing", nil, [NSBundle mainBundle], @"Problem Erasing Settings and Data", @"Title of alert shown when erasing settings fails")];
}

- (void)showMessage:(NSString *)message title:(NSString *)title {
    if (!message) {
        return;
    }
    [iTermWarning showWarningWithTitle:message
                               actions:@[ iTermLocalizedOK() ]
                             accessory:nil
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                               heading:title
                                window:self.view.window];
}

- (IBAction)warning:(id)sender {
    NSString *message;
    NSString *action;
    NSString *path;
    if (@available(macOS 13, *)) {
        message = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.WindowRestorationDisabledMessage13", nil, [NSBundle mainBundle], @"System window restoration has been disabled, which prevents iTerm2 from respecting this setting. Disable ”System Settings > Desktop & Dock > Close windows when quitting an application“ to enable window restoration.", @"Warning shown when macOS window restoration is disabled (macOS 13+)");
        action = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.OpenSystemSettings", nil, [NSBundle mainBundle], @"Open System Settings", @"Button that opens System Settings");
        path = @"/System/Library/PreferencePanes/Dock.prefPane";
    } else {
        message = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.WindowRestorationDisabledMessageLegacy", nil, [NSBundle mainBundle], @"System window restoration has been disabled, which prevents iTerm2 from respecting this setting. Disable System Settings > General > Close windows when quitting an app to enable window restoration.", @"Warning shown when macOS window restoration is disabled (older macOS)");
        action = NSLocalizedStringWithDefaultValue(@"GeneralPrefs.OpenSystemPreferences", nil, [NSBundle mainBundle], @"Open System Preferences", @"Button that opens System Preferences");
        path = @"/System/Library/PreferencePanes/Appearance.prefPane";
    }
    const iTermWarningSelection selection =
    [iTermWarning showWarningWithTitle:message
                               actions:@[ [iTermWarningAction localOnlyActionWithLabel:action], iTermLocalizedOK() ]
                             accessory:nil
                            identifier:@"NoSyncWindowRestorationDisabled"
                           silenceable:kiTermWarningTypePersistent
                               heading:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.WindowRestorationDisabledTitle", nil, [NSBundle mainBundle], @"Window Restoration Disabled", @"Title of window-restoration-disabled warning")
                                window:self.view.window];
    if (selection == kiTermWarningSelection0) {
        [[NSWorkspace sharedWorkspace] it_openURL:[NSURL fileURLWithPath:path]
                                           target:nil
                                            style:iTermOpenStyleTab
                                           window:self.view.window];
    }
}


- (IBAction)browseCustomFolder:(id)sender {
    [self choosePrefsCustomFolder];
}

- (IBAction)browseScriptsFolder:(id)sender {
    [self chooseCustomScriptsFolder];
}

- (IBAction)pushToCustomFolder:(id)sender {
    [[iTermRemotePreferences sharedInstance] saveLocalUserDefaultsToRemotePrefs];
}

- (IBAction)advancedGPU:(NSView *)sender {
    [self.view.window beginSheet:_advancedGPUWindowController.window completionHandler:^(NSModalResponse returnCode) {
    }];
}

- (IBAction)showBrowserScriptingPermissions:(id)sender {
    [iTermScriptingPermissionsWindowController presentSheetFor:self.view.window];
}

- (IBAction)pythonAPIAuthHelp:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://iterm2.com/python-api-auth.html"]
                                       target:nil
                                        style:iTermOpenStyleTab
                                       window:self.view.window];
}

- (IBAction)resetAIPrompt:(id)sender {
    NSString *key = [self keyForCurrentlySelectedAIPrompt];
    NSString *defaultValue = [iTermPreferences defaultObjectForKey:key] ?: @"";
    [self setString:defaultValue forKey:key];
    [_aiPrompt.textStorage setAttributedString:[NSAttributedString attributedStringWithString:defaultValue
                                                                                   attributes:_aiPrompt.typingAttributes]];
    [self updateAIPromptWarning];
}

- (IBAction)aiPromptHelp:(id)sender {
    NSString *text =
        [NSString stringWithContentsOfFile:[[NSBundle bundleForClass:[self class]] pathForResource:@"ai-prompt-help"
                                                                                            ofType:@"md"]
                                  encoding:NSUTF8StringEncoding
                                     error:nil];

    [(NSView *)sender it_showInformativeMessageWithMarkdown:text];
}

#pragma mark - Notifications

- (void)savedArrangementChanged:(id)sender {
    PreferenceInfo *info = [self infoForControl:_openWindowsAtStartup];
    [self updateValueForInfo:info];
    [_openDefaultWindowArrangementItem setEnabled:[WindowArrangements count] > 0];
}

// The API helper just noticed that the file's contents changed.
- (void)didRevertPythonAuthenticationMethod:(NSNotification *)notification {
    [self updateAPIEnabledState];
}

- (void)preferenceDidChangeFromOtherPanel:(NSNotification *)notification {
    [self updateAlwaysOpenLegend];
    [super preferenceDidChangeFromOtherPanel:notification];
}


#pragma mark - Remote Prefs

- (void)updateCustomScriptsFolderViews {
    BOOL haveCustomFolder = [iTermPreferences boolForKey:kPreferenceKeyUseCustomScriptsFolder];
    _browseCustomScriptsFolder.enabled = haveCustomFolder;
    _customScriptsFolder.enabled = haveCustomFolder;
    if (haveCustomFolder) {
        _customScriptsFolderWarning.alphaValue = 1;
    } else {
        if (_customScriptsFolder.stringValue.length > 0) {
            _customScriptsFolderWarning.alphaValue = 0.5;
        } else {
            _customScriptsFolderWarning.alphaValue = 0;
        }
    }
    const BOOL locationIsValid = [[NSFileManager defaultManager] customScriptsFolderIsValid:_customScriptsFolder.stringValue];
    _customScriptsFolderWarning.image = locationIsValid ? [NSImage it_imageNamed:@"CheckMark" forClass:self.class] : [NSImage it_imageNamed:@"WarningSign" forClass:self.class];
}

- (void)updateRemotePrefsViews {
    BOOL shouldLoadRemotePrefs =
        [iTermPreferences boolForKey:kPreferenceKeyLoadPrefsFromCustomFolder];
    [_browseCustomFolder setEnabled:shouldLoadRemotePrefs];
    [_prefsCustomFolder setEnabled:shouldLoadRemotePrefs];

    if (shouldLoadRemotePrefs) {
        _prefsDirWarning.alphaValue = 1;
    } else {
        if (_prefsCustomFolder.stringValue.length > 0) {
            _prefsDirWarning.alphaValue = 0.5;
        } else {
            _prefsDirWarning.alphaValue = 0;
        }
    }

    BOOL remoteLocationIsValid = [[iTermRemotePreferences sharedInstance] remoteLocationIsValid];
    _prefsDirWarning.image = remoteLocationIsValid ? [NSImage it_imageNamed:@"CheckMark" forClass:self.class] : [NSImage it_imageNamed:@"WarningSign" forClass:self.class];
    BOOL isValidFile = (shouldLoadRemotePrefs &&
                        remoteLocationIsValid &&
                        ![[iTermRemotePreferences sharedInstance] remoteLocationIsURL]);
    [_saveChanges setEnabled:isValidFile];
    [_saveChangesLabel setLabelEnabled:isValidFile];
    [_pushToCustomFolder setEnabled:isValidFile];
}

- (void)useCustomScriptsFolderDidChange {
    const BOOL newValue = [iTermPreferences boolForKey:kPreferenceKeyUseCustomScriptsFolder];
    [self updateCustomScriptsFolderViews];
    if (newValue) {
        // Just turned it on
        if ([[_customScriptsFolder stringValue] length] == 0) {
            // Filed was initially empty so browse for a dir.
            if ([self chooseCustomScriptsFolder]) {
                [[NSNotificationCenter defaultCenter] postNotificationName:iTermScriptsFolderDidChange object:nil];
            }
        }
    }
    [self updateCustomScriptsFolderViews];
}

- (void)loadPrefsFromCustomFolderDidChangeByUI:(BOOL)byUI {
    BOOL shouldLoadRemotePrefs = [iTermPreferences boolForKey:kPreferenceKeyLoadPrefsFromCustomFolder];
    [self updateRemotePrefsViews];
    if (shouldLoadRemotePrefs && byUI) {
        // Just turned it on.
#if DEBUG
        const BOOL gitlab = [iTermPreferences gitlabURLOnPasteboard] != nil;
#else
        const BOOL gitlab = NO;
#endif
        if ([[_prefsCustomFolder stringValue] length] == 0 && !gitlab) {
            // Field was initially empty so browse for a dir.
            if ([self choosePrefsCustomFolder]) {
                // User didn't hit cancel; if he chose a writable directory, ask if he wants to write to it.
                if ([[iTermRemotePreferences sharedInstance] remoteLocationIsValid]) {
                    const iTermWarningSelection selection =
                        [iTermWarning showWarningWithTitle:@""
                                                   actions:@[ iTermLocalizedCopy(),
                                                              NSLocalizedStringWithDefaultValue(@"GeneralPrefs.DontCopy", nil, [NSBundle mainBundle], @"Don’t Copy", @"Button declining to copy settings") ]
                                                 accessory:nil
                                                identifier:nil
                                               silenceable:kiTermWarningTypePersistent
                                                   heading:NSLocalizedStringWithDefaultValue(@"GeneralPrefs.CopyLocalSettingsPrompt", nil, [NSBundle mainBundle], @"Copy local settings to custom folder now?", @"Prompt asking whether to copy local settings into the newly chosen custom prefs folder")
                                                    window:nil];
                    if (selection == kiTermWarningSelection0) {
                        [[iTermRemotePreferences sharedInstance] saveLocalUserDefaultsToRemotePrefs];
                    }
                }
            }
        }
    }
    if (!byUI && (_loadPrefsFromCustomFolder.state == NSControlStateValueOn) != shouldLoadRemotePrefs) {
        _loadPrefsFromCustomFolder.state = shouldLoadRemotePrefs ? NSControlStateValueOn : NSControlStateValueOff;
    }
    [self updateRemotePrefsViews];
}

- (BOOL)chooseCustomScriptsFolder {
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    [panel setCanChooseFiles:NO];
    [panel setCanChooseDirectories:YES];
    [panel setAllowsMultipleSelection:NO];

    if ([panel runModal] == NSModalResponseOK && panel.directoryURL.path) {
        [_customScriptsFolder setStringValue:panel.directoryURL.path];
        [self settingChanged:_customScriptsFolder];
        return YES;
    }  else {
        return NO;
    }
}

- (BOOL)choosePrefsCustomFolder {
    NSOpenPanel* panel = [NSOpenPanel openPanel];
    [panel setCanChooseFiles:NO];
    [panel setCanChooseDirectories:YES];
    [panel setAllowsMultipleSelection:NO];

    if ([panel runModal] == NSModalResponseOK && panel.directoryURL.path) {
        [_prefsCustomFolder setStringValue:panel.directoryURL.path];
        [self settingChanged:_prefsCustomFolder];
        return YES;
    }  else {
        return NO;
    }
}

- (NSTabView *)tabView {
    return _tabView;
}

- (CGFloat)minimumWidth {
    return 598;
}

@end
