/*
 **  iTermApplicationDelegate.m
 **
 **  Copyright (c) 2002, 2003
 **
 **  Author: Fabian, Ujwal S. Setlur
 **          Initial code by Kiichi Kusama
 **
 **  Project: iTerm
 **
 **  Description: Implements the main application delegate and handles the addressbook functions.
 **
 **  This program is free software; you can redistribute it and/or modify
 **  it under the terms of the GNU General Public License as published by
 **  the Free Software Foundation; either version 2 of the License, or
 **  (at your option) any later version.
 **
 **  This program is distributed in the hope that it will be useful,
 **  but WITHOUT ANY WARRANTY; without even the implied warranty of
 **  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 **  GNU General Public License for more details.
 **
 **  You should have received a copy of the GNU General Public License
 **  along with this program; if not, write to the Free Software
 **  Foundation, Inc., 675 Mass Ave, Cambridge, MA 02139, USA.
 */

#import "iTermExpressionParser.h"
#import "iTermApplicationDelegate.h"

#import "AppearancePreferencesViewController.h"
#import "ColorsMenuItemView.h"
#import "FileTransferManager.h"
#import "ITAddressBookMgr.h"
#import "MovePaneController.h"
#import "NSAppearance+iTerm.h"
#import "NSApplication+iTerm.h"
#import "NSArray+iTerm.h"
#import "NSBundle+iTerm.h"
#import "NSData+GZIP.h"
#import "NSDateFormatterExtras.h"
#import "NSFileManager+iTerm.h"
#import "NSFont+iTerm.h"
#import "NSMenu+iTerm.h"
#import "NSObject+iTerm.h"
#import "NSStringITerm.h"
#import "NSView+RecursiveDescription.h"
#import "NSView+iTerm.h"
#import "NSWindow+iTerm.h"
#import "NSWorkspace+iTerm.h"
#import "PTYSession.h"
#import "PTYTab.h"
#import "PTYTextView.h"
#import "PTYTextView+ARC.h"
#import "iTermSelection.h"
#import "PTYWindow.h"
#import "PreferencePanel.h"
#import "PseudoTerminal.h"
#import "PseudoTerminalRestorer.h"
#import "TmuxController.h"
#import "TmuxControllerRegistry.h"
#import "TmuxDashboardController.h"
#import "ToastWindowController.h"
#import "VT100Terminal.h"
#import "iTerm2SharedARC-Swift.h"
#import "iTermGraphDatabase.h"
#import "iTermAPIHelper.h"
#import "iTermAboutWindowController.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermAdvancedSettingsModel.h"
#import "iTermBuiltInFunctions.h"
#import "iTermBuriedSessions.h"
#import "iTermColorPresets.h"
#import "iTermController.h"
#import "iTermDependencyEditorWindowController.h"
#import "iTermFileDescriptorSocketPath.h"
#import "iTermFullScreenWindowManager.h"
#import "iTermGlobalScopeController.h"
#import "iTermGlobalSearchWindowController.h"
#import "iTermHotKeyController.h"
#import "iTermHotKeyProfileBindingController.h"
#import "iTermLSOF.h"
#import "iTermLaunchExperienceController.h"
#import "iTermLaunchServices.h"
#import "iTermLoggingHelper.h"
#import "iTermMenuBarObserver.h"
#import "iTermMigrationHelper.h"
#import "iTermModifierRemapper.h"
#import "iTermNotificationController.h"
#import "iTermOnboardingWindowController.h"
#import "iTermOpenQuicklyWindowController.h"
#import "iTermOrphanServerAdopter.h"
#import "iTermPasswordManagerWindowController.h"
#import "iTermPasteHelper.h"
#import "iTermPreciseTimer.h"
#import "iTermPreferences.h"
#import "iTermPreferences.h"
#import "iTermProfileModelJournal.h"
#import "iTermProfilePreferences.h"
#import "iTermProfilesMenuController.h"
#import "iTermProfilesWindowController.h"
#import "iTermPromptOnCloseReason.h"
#import "iTermPythonRuntimeDownloader.h"
#import "iTermQuickLookController.h"
#import "iTermRecordingCodec.h"
#import "iTermRemotePreferences.h"
#import "iTermRemotePreferences.h"
#import "iTermRestorableSession.h"
#import "iTermRestorableStateController.h"
#import "iTermScriptConsole.h"
#import "iTermScriptFunctionCall.h"
#import "iTermScriptHistory.h"
#import "iTermScriptImporter.h"
#import "iTermScriptsMenuController.h"
#import "iTermSecureKeyboardEntryController.h"
#import "SFSymbolEnum/SFSymbolEnum.h"
#import "iTermSessionFactory.h"
#import "iTermSessionLauncher.h"
#import "iTermSubpixelModelBuilder.h"
#import "iTermSystemVersion.h"
#import "iTermTipController.h"
#import "iTermTipWindowController.h"
#import "iTermToolbeltView.h"
#import "iTermURLStore.h"
#import "iTermUserDefaults.h"
#import "iTermUserDefaultsObserver.h"
#import "iTermWarning.h"
#import "iTermWebSocketCookieJar.h"
#import <Quartz/Quartz.h>
#import <objc/runtime.h>

#include "iTermFileDescriptorClient.h"
#include <libproc.h>
#include <sys/stat.h>
#include <unistd.h>

@import Sparkle;

static NSString *kUseBackgroundPatternIndicatorKey = @"Use background pattern indicator";
NSString *kUseBackgroundPatternIndicatorChangedNotification = @"kUseBackgroundPatternIndicatorChangedNotification";
NSString *const kSavedArrangementDidChangeNotification = @"kSavedArrangementDidChangeNotification";
NSString *const kNonTerminalWindowBecameKeyNotification = @"kNonTerminalWindowBecameKeyNotification";
static NSString *const kMarkAlertAction = @"Mark Alert Action";
NSString *const kMarkAlertActionModalAlert = @"Modal Alert";
NSString *const kMarkAlertActionPostNotification = @"Post Notification";
NSString *const kMarkAlertActionRingBell = @"Ring Bell";
NSString *const kShowFullscreenTabsSettingDidChange = @"kShowFullscreenTabsSettingDidChange";
NSString *const iTermDidToggleAlertOnMarksInOffscreenSessionsNotification = @"iTermDidToggleAlertOnMarksInOffscreenSessionsNotification";

static NSString *const kScreenCharRestorableStateKey = @"kScreenCharRestorableStateKey";
static NSString *const kURLStoreRestorableStateKey = @"kURLStoreRestorableStateKey";
static NSString *const kHotkeyWindowRestorableState = @"kHotkeyWindowRestorableState";  // deprecated
static NSString *const kHotkeyWindowsRestorableStates = @"kHotkeyWindowsRestorableState";  // deprecated
static NSString *const iTermBuriedSessionState = @"iTermBuriedSessionState";
static NSString *const iTermUndoCloseState = @"iTermUndoCloseState";
static NSString *const kPortholeRestorableStateKey = @"kPortholeRestorableStateKey";
static NSString *const kSessionActivityCounterKey = @"kSessionActivityCounter";  // NSNumber (NSInteger) high-water mark.

static NSString *const kRestoreDefaultWindowArrangementShortcut = @"R";
NSString *const iTermApplicationWillTerminate = @"iTermApplicationWillTerminate";
NSString *const iTermDownloadsMenuAXIdentifier = @"iTerm.DownloadsMenu";
NSString *const iTermUploadsMenuAXIdentifier = @"iTerm.UploadsMenu";

static BOOL gStartupActivitiesPerformed = NO;
// Prior to 8/7/11, there was only one window arrangement, always called Default.
static NSString *LEGACY_DEFAULT_ARRANGEMENT_NAME = @"Default";
static BOOL hasBecomeActive = NO;

@interface iTermApplicationDelegate () <
    iTermGraphCodable,
    iTermOrphanServerAdopterDelegate,
    iTermPasswordManagerDelegate,
    iTermRestorableStateControllerDelegate,
    iTermSoftwareUpdaterDelegate,
    iTermUntitledWindowStateMachineDelegate,
    NSMenuDelegate,
    NSMenuItemValidation>

@property(nonatomic, readwrite) BOOL workspaceSessionActive;

@end


@implementation iTermApplicationDelegate {
    iTermPasswordManagerWindowController *_passwordManagerWindowController;

    // Menu items
    IBOutlet NSMenu *bookmarkMenu;
    IBOutlet NSMenu *toolbeltMenu;
    NSMenuItem *downloadsMenu_;
    NSMenuItem *uploadsMenu_;
    IBOutlet NSMenuItem *selectTab;
    IBOutlet NSMenuItem *irPrev;
    IBOutlet NSMenuItem *windowArrangements_;
    IBOutlet NSMenuItem *windowArrangementsAsTabs_;
    IBOutlet NSMenuItem *_installPythonRuntime;
    IBOutlet NSMenu *_buriedSessions;
    NSMenu *_statusIconBuriedSessions;  // unsafe unretained
    IBOutlet NSMenu *_scriptsMenu;
    IBOutlet NSMenuItem *_composerMenuItem;
    IBOutlet NSMenuItem *_removeRecentProfilesFromDockMenuItem;
    IBOutlet NSMenuItem *showFullScreenTabs;
    IBOutlet NSMenuItem *useTransparency;
    IBOutlet NSMenuItem *maximizePane;
    IBOutlet NSMenuItem *_showTipOfTheDay;  // Here because we must remove it for older OS versions.
    BOOL quittingBecauseLastWindowClosed_;

    IBOutlet NSMenuItem *_splitHorizontallyWithCurrentProfile;
    IBOutlet NSMenuItem *_splitVerticallyWithCurrentProfile;
    IBOutlet NSMenuItem *_splitHorizontally;
    IBOutlet NSMenuItem *_splitVertically;
    IBOutlet NSMenuItem *_triggers;
    IBOutlet NSMenuItem *_enterFullScreenMenuItem;
    IBOutlet NSMenu *_iterm2Menu;
    IBOutlet NSMenuItem *_captureGPUFrameMenuItem;
    // Debug-only "Check Settings Control Truncation" item. Declared in all builds
    // so the XIB outlet always resolves; removed at nib-load time when ITERM_DEBUG
    // is not defined (see -awakeFromNib).
    IBOutlet NSMenuItem *_checkSettingsTruncationMenuItem;
    IBOutlet NSMenuItem *_namedMarksMenuItem;
    IBOutlet NSMenuItem *_toolbeltMenuItem;
    IBOutlet NSMenuItem *_webMenuItem;
    IBOutlet NSMenuItem *_archivesMenuItem;
    
    // If set, skip performing launch actions.
    BOOL quiet_;
    NSDate* launchTime_;

    // Cross app request forgery prevention token. Get this with applescript and then include
    // in a URI request.
    NSString *token_;

    // Set to YES when applicationDidFinishLaunching: is called.
    BOOL finishedLaunching_;

    BOOL userHasInteractedWithAnySession_;  // Disables min 10-second running time

    // If the advanced pref to turn off app nap is enabled, then we hold a reference to this
    // NSProcessInfo-provided object to make the system think we're doing something important.
    id<NSObject> _appNapStoppingActivity;

    BOOL _sparkleRestarting;  // Is Sparkle about to restart the app?
    BOOL _quitInstallsUpdate;  // Will Sparkle install a staged update after this quit?

    BOOL _orphansAdopted;  // Have orphan servers been adopted?
    // Launch-time session restoration bookkeeping for AI chat watchers. See
    // -maybeReportSessionRestorationComplete.
    BOOL _windowRestorationFinished;  // restoreWindowsWithCompletion: completed
    BOOL _postRestorationStepsFinished;  // buried/orphan/workgroup steps ran
    BOOL _sessionRestorationReported;  // AI chat has been told
    id _sessionRestorationDecodeObserver;

    NSArray<NSDictionary *> *_buriedSessionsState;

    iTermScriptsMenuController *_scriptsMenuController;
    BOOL _disableTermination;

    iTermFocusFollowsMouseController *_focusFollowsMouseController;
    iTermGlobalScopeController *_globalScopeController;
    iTermUserDefaultsObserver *_userDefaultsObserver;
    iTermRestorableStateController *_restorableStateController;
    iTermUntitledWindowStateMachine *_untitledWindowStateMachine;
    iTermGlobalSearchWindowController *_globalSearchWindowController;
}

+ (BOOL)isCompareRenderingMode {
    static BOOL result;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSArray *arguments = [[NSProcessInfo processInfo] arguments];
        for (NSString *arg in arguments) {
            if ([arg isEqualToString:@"-compare-rendering"]) {
                result = YES;
                return;
            }
        }
    });
    return result;
}

static NSModalResponse iTermCompareRenderingRunModal(id self, SEL _cmd) {
    return NSAlertFirstButtonReturn;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        if ([iTermApplicationDelegate isCompareRenderingMode]) {
            // Suppress all alerts in compare-rendering mode. macOS's
            // NSPersistentUIRestorer may show a "unexpectedly quit while
            // reopening windows" alert via -[NSAlert runModal] and we
            // can't prevent it through public API.
            Method m = class_getInstanceMethod([NSAlert class], @selector(runModal));
            method_setImplementation(m, (IMP)iTermCompareRenderingRunModal);
        }
        _untitledWindowStateMachine = [[iTermUntitledWindowStateMachine alloc] init];
        _untitledWindowStateMachine.delegate = self;
        if ([iTermAdvancedSettingsModel useRestorableStateController] &&
            ![[NSApplication sharedApplication] isRunningUnitTests] &&
            ![iTermApplicationDelegate isCompareRenderingMode]) {
            _restorableStateController = [iTermRestorableStateController sharedInstance];
            _restorableStateController.delegate = self;
        }
        // Add ourselves as an observer for notifications.
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(reloadMenus:)
                                                     name:@"iTermWindowBecameKey"
                                                   object:nil];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(updateAddressBookMenu:)
                                                     name:kReloadAddressBookNotification
                                                   object:nil];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(buildSessionSubmenu:)
                                                     name:@"iTermNumberOfSessionsDidChange"
                                                   object:nil];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(buildSessionSubmenu:)
                                                     name:@"iTermNameOfSessionDidChange"
                                                   object:nil];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(reloadSessionMenus:)
                                                     name:iTermSessionBecameKey
                                                   object:nil];

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(windowArrangementsDidChange:)
                                                     name:kSavedArrangementDidChangeNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(toolDidToggle:)
                                                     name:@"iTermToolToggled"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(currentSessionDidChange)
                                                     name:kCurrentSessionDidChange
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(windowDidChangeKeyStatus:)
                                                     name:NSWindowDidBecomeKeyNotification
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(windowDidChangeKeyStatus:)
                                                     name:NSWindowDidResignKeyNotification
                                                   object:nil];

        [[NSAppleEventManager sharedAppleEventManager] setEventHandler:self
                                                           andSelector:@selector(getUrl:withReplyEvent:)
                                                         forEventClass:kInternetEventClass
                                                            andEventID:kAEGetURL];
        [[iTermOrphanServerAdopter sharedInstance] setDelegate:self];
        launchTime_ = [[NSDate date] retain];
        _workspaceSessionActive = YES;
        _focusFollowsMouseController = [[iTermFocusFollowsMouseController alloc] init];
    }

    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[[NSWorkspace sharedWorkspace] notificationCenter] removeObserver:self];
    [_appNapStoppingActivity release];
    [_focusFollowsMouseController release];
    [_globalScopeController release];
    [_untitledWindowStateMachine release];

    [super dealloc];
}

#pragma mark - Interface Builder

// -[NSMenu removeItem:] throws when the item is nil. An outlet can be nil when the binary loads a
// MainMenu nib that predates the item, which has been seen in the field right after an update.
- (void)removeMenuItemFromItsMenu:(NSMenuItem *)item {
    if (!item) {
        DLog(@"Not removing a nil menu item");
        return;
    }
    [item.menu removeItem:item];
}

- (void)awakeFromNib {
    [ArchivesMenuBuilder setShared:[[ArchivesMenuBuilder alloc] initWithMenuItem:_archivesMenuItem]];

    NSMenu *viewMenu = [self topLevelViewWithIdentifier:@"View"];
    [viewMenu addItem:[NSMenuItem separatorItem]];

    NSSize tabColorViewSize = [ColorsMenuItemView preferredSize];
    ColorsMenuItemView *labelTrackView = [[[ColorsMenuItemView alloc]
                                           initWithFrame:NSMakeRect(0, 0, tabColorViewSize.width, tabColorViewSize.height)] autorelease];
    [self addMenuItemView:labelTrackView toMenu:viewMenu title:NSLocalizedStringWithDefaultValue(@"ViewMenu.CurrentTabColor", nil, [NSBundle mainBundle], @"Current Tab Color", @"View menu item label for the current tab color picker")];

    if (![iTermTipController sharedInstance]) {
        [self removeMenuItemFromItsMenu:_showTipOfTheDay];
    }

    if ([iTermAdvancedSettingsModel showHintsInSplitPaneMenuItems]) {
        // Localization unneeded
        _splitHorizontally.title = [@"─⃞ " stringByAppendingString:_splitHorizontally.title];
        // Localization unneeded
        _splitHorizontallyWithCurrentProfile.title = [@"─⃞ " stringByAppendingString:_splitHorizontallyWithCurrentProfile.title];
        // Localization unneeded
        _splitVertically.title = [@"│⃞ " stringByAppendingString:_splitVertically.title];
        // Localization unneeded
        _splitVerticallyWithCurrentProfile.title = [@"│⃞ " stringByAppendingString:_splitVerticallyWithCurrentProfile.title];
    }

    BOOL isReleaseBuild = YES;
#if BETA
    isReleaseBuild = NO;
#else
    {
        NSString *version = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleShortVersionString"];
        if ([version isEqual:@"unknown"] || [version containsString:@".git."] || [version hasSuffix:@"-adhoc"]) {
            isReleaseBuild = NO;
        }
    }
#endif
    if (isReleaseBuild) {
        [self removeMenuItemFromItsMenu:_captureGPUFrameMenuItem];
    }
#if !ITERM_DEBUG
    // "Check Settings Control Truncation" is a Development-only diagnostic; drop it
    // from the menu in every build that doesn't define ITERM_DEBUG.
    [self removeMenuItemFromItsMenu:_checkSettingsTruncationMenuItem];
#endif

    [[iTermBuriedSessions sharedInstance] setMenus:[NSArray arrayWithObjects:_buriedSessions, _statusIconBuriedSessions, nil]];
    _triggers.submenu.delegate = self;
    _namedMarksMenuItem.submenu.delegate = self;
    [[iTermMainMenuMangler instance] startWithWeb:_webMenuItem];
    
    // Set menu item icons for macOS 26+
#if DEBUG
    if (NSClassFromString(@"XCTestCase") == nil) {
        // Not running in a test
        [[iTermMainMenuMangler instance] checkIcons];
    }
#endif
    if (@available(macOS 26.0, *)) {
        [[iTermMainMenuMangler instance] setIcons];
    }
}

- (BOOL)validateMenuItem:(NSMenuItem *)menuItem {
    const SEL action = [menuItem action];
    if (action == @selector(newSessionInTabAtIndex:) ||
        action == @selector(newSession:) ||
        action == @selector(newSessionWithSameProfile:)) {
        // When the current window's layout is locked, refuse to add a tab to a
        // window that already has one. Opening a brand-new window (no current
        // terminal, or one with no tabs) is unaffected, and so are the New
        // Window commands, which use different selectors.
        PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
        if (term.layoutLocked && term.tabs.count > 0) {
            return NO;
        }
    }
    if (action == @selector(installAlreadyDownloadedPythonRuntime:)) {
        // Installing a hand-downloaded LEGACY runtime zip is meaningless under the uv
        // backend. (installPythonRuntime: is not disabled here: under the gate it routes
        // to the uv install / check-for-update flow instead, decided in one place in
        // iTermScriptsMenuController updateInstallRuntimeMenuItem.)
        if ([iTermAdvancedSettingsModel pythonRuntimeUsesUV]) {
            return NO;
        }
    }
    if (action == @selector(checkForUpdatesFromMenu:)) {
        return [iTermSoftwareUpdater shared].canCheckForUpdates;
    }
    if (action == @selector(moveSelectedTabsToNewWindow:)) {
        // A terminal window names the count while it has a selection. Without
        // one in the responder chain, don't leave its last count showing.
        menuItem.title = [PseudoTerminal titleForMovingSelectedTabsToNewWindow];
        return NO;
    }
    if ([menuItem action] == @selector(toggleUseBackgroundPatternIndicator:)) {
      [menuItem setState:[self useBackgroundPatternIndicator]];
      return YES;
    } else if ([menuItem action] == @selector(undoCloseSession:)) {
        return [[iTermController sharedInstance] hasRestorableSession];
    } else if ([menuItem action] == @selector(undo:)) {
        return [self validateUndoRedoMenuItem:menuItem selector:@selector(undo:) allowMigration:YES];
    } else if ([menuItem action] == @selector(redo:)) {
        return [self validateUndoRedoMenuItem:menuItem selector:@selector(redo:) allowMigration:NO];
    } else if ([menuItem action] == @selector(enableMarkAlertShowsModalAlert:)) {
        [menuItem setState:[[self markAlertAction] isEqualToString:kMarkAlertActionModalAlert] ? NSControlStateValueOn : NSControlStateValueOff];
        return YES;
    } else if ([menuItem action] == @selector(enableMarkAlertPostsNotification:)) {
        [menuItem setState:[[self markAlertAction] isEqualToString:kMarkAlertActionPostNotification] ? NSControlStateValueOn : NSControlStateValueOff];
        return YES;
    } else if ([menuItem action] == @selector(enableMarkAlertRingsBell:)) {
        [menuItem setState:[[self markAlertAction] isEqualToString:kMarkAlertActionRingBell] ? NSControlStateValueOn : NSControlStateValueOff];
        return YES;
    } else if ([menuItem action] == @selector(makeDefaultTerminal:)) {
        return ![[iTermLaunchServices sharedInstance] iTermIsDefaultTerminal];
    } else if ([menuItem action] == @selector(installClaudeCodeIntegration:)) {
        return [[iTermClaudeCodeIntegrationMenuController shared] validateInstallMenuItem:menuItem];
    } else if ([menuItem action] == @selector(reinstallClaudeCodeIntegration:)) {
        return [[iTermClaudeCodeIntegrationMenuController shared] validateReinstallMenuItem:menuItem];
    } else if ([menuItem action] == @selector(uninstallClaudeCodeIntegration:)) {
        return [[iTermClaudeCodeIntegrationMenuController shared] validateUninstallMenuItem:menuItem];
    } else if (menuItem == maximizePane) {
        if ([[[iTermController sharedInstance] currentTerminal] inInstantReplay]) {
            // Things get too complex if you allow this. It crashes.
            return NO;
        } else if ([[[[[iTermController sharedInstance] currentTerminal] currentTab] activeSession] isTmuxClient]) {
            return YES;
        } else if ([[[[iTermController sharedInstance] currentTerminal] currentTab] floatingPaneForSession:[[[iTermController sharedInstance] currentTerminal] currentSession]]) {
            // A float can always be maximized within its tab.
            return YES;
        } else if ([[[[iTermController sharedInstance] currentTerminal] currentTab] hasMaximizedPane]) {
            return YES;
        } else if ([[[[iTermController sharedInstance] currentTerminal] currentTab] hasMultipleSessions]) {
            return YES;
        } else {
            return NO;
        }
    } else if ([menuItem action] == @selector(saveCurrentWindowAsArrangement:) ||
               [menuItem action] == @selector(newSessionWithSameProfile:) ||
               [menuItem action] == @selector(newWindowWithSameProfile:)) {
        return [[iTermController sharedInstance] currentTerminal] != nil;
    } else if ([menuItem action] == @selector(toggleFullScreenTabBar:)) {
        [menuItem setState:[iTermPreferences boolForKey:kPreferenceKeyShowFullscreenTabBar] ? NSControlStateValueOn : NSControlStateValueOff];
        return YES;
    } else if ([menuItem action] == @selector(toggleMultiLinePasteWarning:)) {
        if ([iTermWarning warningHandler]) {
            // In a test.
            return YES;
        }
        if (menuItem.tag == 0) {
            menuItem.state = ![iTermAdvancedSettingsModel noSyncDoNotWarnBeforeMultilinePaste] ? NSControlStateValueOn : NSControlStateValueOff;
        } else if (menuItem.tag == 1) {
            menuItem.state = ![iTermAdvancedSettingsModel promptForPasteWhenNotAtPrompt] ? NSControlStateValueOn : NSControlStateValueOff;
            return ![iTermAdvancedSettingsModel noSyncDoNotWarnBeforeMultilinePaste];
        } else if (menuItem.tag == 2) {
            menuItem.state = ![iTermAdvancedSettingsModel noSyncDoNotWarnBeforePastingOneLineEndingInNewlineAtShellPrompt] ? NSControlStateValueOn : NSControlStateValueOff;
        }
        return YES;
    } else if ([menuItem action] == @selector(showTipOfTheDay:)) {
        return ![[iTermTipController sharedInstance] showingTip];
    } else if ([menuItem action] == @selector(toggleSecureInput:)) {
        iTermSecureKeyboardEntryController *controller = [iTermSecureKeyboardEntryController sharedInstance];
        if (controller.isEnabled) {
            if (controller.isDesired) {
                menuItem.state = NSControlStateValueOn;
            } else {
                menuItem.state = NSControlStateValueMixed;
            }
        } else {
            menuItem.state = controller.isDesired ? NSControlStateValueOn : NSControlStateValueOff;
        }
        return YES;
    } else if ([menuItem action] == @selector(togglePinHotkeyWindow:)) {
        iTermProfileHotKey *profileHotkey = self.currentProfileHotkey;
        menuItem.state = profileHotkey.autoHides ? NSControlStateValueOff : NSControlStateValueOn;
        return profileHotkey != nil;
    } else if ([menuItem action] == @selector(clearAllDownloads:)) {
        return downloadsMenu_.submenu.itemArray.count > 2;
    } else if ([menuItem action] == @selector(clearAllUploads:)) {
        return uploadsMenu_.submenu.itemArray.count > 2;
    } else if (menuItem.action == @selector(debugLogging:)) {
        menuItem.state = gDebugLogging ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    } else if (menuItem.action == @selector(showSuppressedAlerts:)) {
        // Always enabled: even with nothing suppressed, the panel hosts the
        // "always show alerts with remembered selections" toggle.
        NSArray<iTermSuppressedAlert *> *suppressed = [[iTermSuppressedAlerts sharedInstance] currentlySuppressedAlerts];
        const NSInteger n = suppressed.count;
        if (n == 0) {
            menuItem.title = NSLocalizedStringWithDefaultValue(@"SuppressedAlertsMenu.Title", nil, [NSBundle mainBundle], @"Suppressed Alerts…", @"Menu item to open the suppressed-alerts panel when none are suppressed");
            return YES;
        }
        NSString *countPart = [NSString localizedStringWithFormat:NSLocalizedStringWithDefaultValue(@"SuppressedAlertsMenu.AlertsSuppressed", nil, [NSBundle mainBundle], @"%ld Alerts Suppressed", @"Menu title; %ld is the number of suppressed alerts"), (long)n];
        NSDate *recent = suppressed.firstObject.lastSuppressed;
        if (recent) {
            NSString *rel = [NSDateFormatter compactDateDifferenceStringFromDate:recent];
            menuItem.title = [NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"SuppressedAlertsMenu.CountWithTime", nil, [NSBundle mainBundle], @"%1$@ (%2$@ ago)…", @"Suppressed-alerts menu title; first %@ is the count phrase, second %@ is a relative time"), countPart, rel];
        } else {
            menuItem.title = [NSString stringWithFormat:@"%@…", countPart];
        }
        return YES;
    } else if (menuItem.action == @selector(arrangeSplitPanesEvenly:)) {
        PTYTab *tab = [[[iTermController sharedInstance] currentTerminal] currentTab];
        return (tab.tiledSessions.count > 0 && !tab.isMaximized);
    } else if (menuItem.action == @selector(cascadeWindows:)) {
        return [[iTermController sharedInstance] canCascadeWindows];
    } else if (menuItem.action == @selector(makeScreenshot:)) {
        PTYTab *tab = [[[iTermController sharedInstance] currentTerminal] currentTab];
        return tab != nil;
    } else if (menuItem.action == @selector(promptToConvertTabsToSpacesWhenPasting:)) {
        menuItem.state = [iTermPasteHelper promptToConvertTabsToSpacesWhenPasting] ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    } else if (menuItem.action == @selector(newTmuxWindow:) ||
               menuItem.action == @selector(newTmuxTab:)) {
        return [[TmuxControllerRegistry sharedInstance] numberOfClients];
    } else if (menuItem.action == @selector(toggleTriggerEnabled:)) {
        // The menu is only populated when there's a current session, so this is always valid.
        return YES;
    } else if (menuItem.action == @selector(toggleDisableTransparencyForActiveWindow:)) {
        const BOOL value = [iTermPreferences boolForKey:kPreferenceKeyDisableTransparencyForKeyWindow];
        menuItem.state = value ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    } else if (menuItem.action == @selector(toggleAlertOnMarksInOffscreenSessions:)) {
        menuItem.state = [iTermPreferences boolForKey:kPreferenceKeyAlertOnMarksInOffscreenSessions];
        return YES;
    } else if (menuItem.action == @selector(clearFindString:)) {
        NSPasteboard *findPasteboard = [NSPasteboard pasteboardWithName:NSPasteboardNameFind];
        NSString *content = [findPasteboard stringForType:NSPasteboardTypeString];
        if (content == nil) {
            return findPasteboard.pasteboardItems.count > 0;
        }
        if ([content isEqualToString:@""]) {
            return NO;
        }
        return YES;
#if DEBUG
    } else if (menuItem.action == @selector(toggleKeyRecording:)) {
        menuItem.state = iTermKeyEventRecorder.instance != nil ? NSControlStateValueOn : NSControlStateValueOff;
        return YES;
    } else if (menuItem.action == @selector(replayRecordedKeys:)) {
        return iTermController.sharedInstance.currentTerminal != nil && [self pidForReplay] != 0;
#endif
    } else if (menuItem.action == @selector(toggleToolbeltTool:)) {
        ProfileType profileType = [[[[[iTermController sharedInstance] currentTerminal] currentSession] profile] profileType];
        if (profileType == 0) {
            return NO;
        }
        return !!(menuItem.tag & profileType);
    } else if (menuItem.action == @selector(newSessionAlternate:)) {
        menuItem.title = [self alternateNewSessionShouldOpenAtEnd] ? NSLocalizedStringWithDefaultValue(@"NewSessionMenu.NewTabAtEnd", nil, [NSBundle mainBundle], @"New Tab At End", @"Menu item to open a new tab at the end of the tab bar") : NSLocalizedStringWithDefaultValue(@"NewSessionMenu.NewTabNextToCurrent", nil, [NSBundle mainBundle], @"New Tab Next to Current Tab", @"Menu item to open a new tab next to the current tab");
        return YES;
    } else {
        return YES;
    }
}

- (NSResponder *)firstResponderForMenuItem:(NSMenuItem *)menuItem {
    NSResponder *responder = [[NSApp keyWindow] firstResponder];
    while (responder) {
        if ([responder respondsToSelector:menuItem.action]) {
            return responder;
        }
        responder = [responder nextResponder];
    }
    return nil;
}

#pragma mark - APIs

- (BOOL)isAppleScriptTestApp {
    return [[[NSBundle mainBundle] bundleIdentifier] containsString:@"applescript"];
}

- (BOOL)isRunningOnTravis {
    NSString *travis = [[[NSProcessInfo processInfo] environment] objectForKey:@"TRAVIS"];
    return [travis isEqualToString:@"true"];
}

- (void)userDidInteractWithASession {
    userHasInteractedWithAnySession_ = YES;
}

- (void)openPasswordManagerToAccountName:(NSString *)name
                               inSession:(PTYSession *)session
                                 forUser:(BOOL)forUser
                         didSendUserName:(void (^)(void))didSendUserName {
    id<iTermWindowController> term = [[iTermController sharedInstance] currentTerminal];
    if (session) {
        [session reveal];  // Unbury if needed. Otherwise there is no parent window. Issue 9734
        term = session.delegate.realParentWindow;
    }
    if (term) {
        DLog(@"Open password manager as sheet in terminal %@", term);
        return [term openPasswordManagerToAccountName:name
                                            inSession:session
                                              forUser:forUser
                                      didSendUserName:didSendUserName];
    } else {
        DLog(@"Open password manager as standalone window");
        NSWindow *existingWindow = _passwordManagerWindowController.isWindowLoaded ? _passwordManagerWindowController.window : nil;
        // A minimized window counts as closed, so it errs toward authenticating again. So
        // does a window whose open ended (for example, a lock) while it stayed on screen.
        const BOOL windowIsOpen = existingWindow.isVisible && _passwordManagerWindowController.isOpen;
        switch ([iTermPasswordManagerStandaloneOpen actionWithHasWindowController:_passwordManagerWindowController != nil
                                                                     windowIsOpen:windowIsOpen]) {
            case iTermPasswordManagerStandaloneOpenActionCreate:
                _passwordManagerWindowController = [[iTermPasswordManagerWindowController alloc] init];
                _passwordManagerWindowController.delegate = self;
                break;
            case iTermPasswordManagerStandaloneOpenActionReopen:
                // Each open authenticates as the mode requires, as a new window would.
                [_passwordManagerWindowController reopen];
                break;
            case iTermPasswordManagerStandaloneOpenActionBringToFront:
                break;
        }
        _passwordManagerWindowController.sendUserByDefault = forUser;
        _passwordManagerWindowController.didSendUserName = didSendUserName;
        [[_passwordManagerWindowController window] makeKeyAndOrderFront:nil];
        [_passwordManagerWindowController selectAccountName:name];
    }
}

- (void)openPasswordManagerToAccountName:(NSString *)name inSession:(PTYSession *)session {
    [self openPasswordManagerToAccountName:name
                                 inSession:session
                                   forUser:NO
                           didSendUserName:nil];
}

- (BOOL)warnBeforeMultiLinePaste {
    if ([iTermWarning warningHandler]) {
        // In a test.
        return YES;
    }
    return ![iTermAdvancedSettingsModel noSyncDoNotWarnBeforeMultilinePaste];
}

- (void)makeHotKeyWindowKeyIfOpen {
    for (PseudoTerminal* term in [self terminals]) {
        if ([term isHotKeyWindow] && [[term window] alphaValue] == 1) {
            [[term window] makeKeyAndOrderFront:self];
        }
    }
}

- (void)updateMaximizePaneMenuItem {
    PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
    iTermFloatingPaneView *floatingPane = [term.currentTab floatingPaneForSession:term.currentSession];
    const BOOL maximized = floatingPane ? floatingPane.showsAsMaximized : [term.currentTab hasMaximizedPane];
    [maximizePane setState:maximized ? NSControlStateValueOn : NSControlStateValueOff];
}

- (void)updateUseTransparencyMenuItem {
    [useTransparency setState:[[[iTermController sharedInstance] currentTerminal] useTransparency] ? NSControlStateValueOn : NSControlStateValueOff];
}

- (NSString *)markAlertAction {
    NSString *action = [[iTermUserDefaults userDefaults] objectForKey:kMarkAlertAction];
    if (!action) {
        return kMarkAlertActionPostNotification;
    } else {
        return action;
    }
}

- (PseudoTerminal *)currentTerminal {
    return [[iTermController sharedInstance] currentTerminal];
}

- (NSArray*)terminals {
    return [[iTermController sharedInstance] terminals];
}

- (BOOL)useBackgroundPatternIndicator {
    return [[iTermUserDefaults userDefaults] boolForKey:kUseBackgroundPatternIndicatorKey];
}

- (NSMenu *)downloadsMenu {
    if (!downloadsMenu_) {
        downloadsMenu_ = [[[NSMenuItem alloc] init] autorelease];
        NSString *title = NSLocalizedStringWithDefaultValue(@"DownloadsMenu.Title", nil, [NSBundle mainBundle], @"Downloads", @"Title of the Downloads menu");
        downloadsMenu_.title = title;
        [downloadsMenu_ setAccessibilityIdentifier:iTermDownloadsMenuAXIdentifier];
        NSMenu *mainMenu = [[NSApplication sharedApplication] mainMenu];
        [mainMenu insertItem:downloadsMenu_
                     atIndex:mainMenu.itemArray.count - 1];
        [downloadsMenu_ setSubmenu:[[[NSMenu alloc] initWithTitle:title] autorelease]];

        NSMenuItem *clearAll = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"Menu.ClearAll", nil, [NSBundle mainBundle], @"Clear All", @"Menu item to clear all items") action:@selector(clearAllDownloads:) keyEquivalent:@""] autorelease];
        [downloadsMenu_.submenu addItem:clearAll];
        [downloadsMenu_.submenu addItem:[NSMenuItem separatorItem]];
    }
    return [downloadsMenu_ submenu];
}

- (NSMenu *)uploadsMenu {
    if (!uploadsMenu_) {
        uploadsMenu_ = [[[NSMenuItem alloc] init] autorelease];
        NSString *title = NSLocalizedStringWithDefaultValue(@"UploadsMenu.Title", nil, [NSBundle mainBundle], @"Uploads", @"Title of the Uploads menu");
        uploadsMenu_.title = title;
        [uploadsMenu_ setAccessibilityIdentifier:iTermUploadsMenuAXIdentifier];
        NSMenu *mainMenu = [[NSApplication sharedApplication] mainMenu];
        [mainMenu insertItem:uploadsMenu_
                     atIndex:mainMenu.itemArray.count - 1];
        [uploadsMenu_ setSubmenu:[[[NSMenu alloc] initWithTitle:title] autorelease]];

        NSMenuItem *clearAll = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"Menu.ClearAll", nil, [NSBundle mainBundle], @"Clear All", @"Menu item to clear all items") action:@selector(clearAllUploads:) keyEquivalent:@""] autorelease];
        [uploadsMenu_.submenu addItem:clearAll];
        [uploadsMenu_.submenu addItem:[NSMenuItem separatorItem]];
    }
    return [uploadsMenu_ submenu];
}

- (BOOL)toggleFullScreenHasCmdEnterShortcut {
    return [[_enterFullScreenMenuItem keyEquivalent] isEqualToString:@"\r"];
}

#pragma mark - Application Delegate Overrides

/**
 * The following applescript invokes this method before
 * _performStartupActivities is run and prevents it from being run. Scripts can
 * use it to launch a command in a predictable way if iTerm2 isn't running (and
 * window arrangements won't be restored, etc.)
 *
 * tell application "iTerm"
 *    open file "/com.googlecode.iterm2/commandmode"
 *    // create a terminal if needed, run commands, whatever.
 * end tell
 */
- (BOOL)application:(NSApplication *)theApplication openFile:(NSString *)filename {
    RLog(@"application:%@ openFile:%@", theApplication, RLogRedact(filename, @"[path]"));
    if ([[filename pathExtension] isEqualToString:@"its"]) {
        if (![[NSFileManager defaultManager] homeDirectoryDotDir]) {
            return NO;
        }
        [iTermScriptImporter importScriptFromURL:[NSURL fileURLWithPath:filename]
                                   userInitiated:NO
                                 offerAutoLaunch:NO
                                   callbackQueue:dispatch_get_main_queue()
                                         avoidUI:NO
                                      completion:^(NSString * _Nullable errorMessage, BOOL quiet, NSURL *location) {
            DLog(@"%@", errorMessage);
            if (quiet) {
                return;
            }
            [self->_scriptsMenuController importDidFinishWithErrorMessage:errorMessage
                                                                 location:location
                                                              originalURL:[NSURL fileURLWithPath:filename]];
        }];
        return YES;
    }
    if ([[filename pathExtension] isEqualToString:@"itermtab"]) {
        [ProfileDocument openWithFilename:filename];
        return YES;
    }
    if ([filename hasSuffix:@".itermcolors"]) {
        RLog(@"Importing color presets from %@", RLogRedact(filename, @"[path]"));
        if ([iTermColorPresets importColorPresetFromFile:filename]) {
            [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"ColorPreset.ImportedMessageIn", nil, [NSBundle mainBundle], @"The color scheme was imported and added to presets. You can find it in “%@”.", @"Message telling the user where to find the imported color scheme. %@ is the path to a setting in Settings, such as “Settings › General › Magic › GPU rendering”, shown verbatim. Use words that take the grammatical case themselves so the path needn’t change form (as in German “unter „%@“” or Russian “в разделе «%@»”)."), [iTermSettingsPath pathToReference:iTermSettingsPathReferenceColorPresets]]
                                       actions:@[ iTermLocalizedOK() ]
                                     accessory:nil
                                    identifier:nil
                                   silenceable:kiTermWarningTypePersistent
                                       heading:NSLocalizedStringWithDefaultValue(@"ColorPreset.ImportedTitle", nil, [NSBundle mainBundle], @"Colors Scheme Imported", @"Title when a color scheme was imported")
                                        window:nil];
        }
        return YES;
    }
    if ([filename.pathExtension isEqualToString:@"itr"]) {
        [iTermRecordingCodec loadRecording:[NSURL fileURLWithPath:filename]];
        return YES;
    }
    if ([filename.pathExtension isEqualToString:@"iterm2arrangement"]) {
        [[iTermController sharedInstance] importWindowArrangementAtPath:filename asTabsInTerminal:nil];
        return YES;
    }
    if ([filename.pathExtension isEqualToString:@"it2triggers"]) {
        [TriggerController importTriggersFromFile:filename];
        return YES;
    }
    if ([filename.pathExtension isEqualToString:@"iterm2passwords"]) {
        [iTermPasswordArchiveController importPasswordsFromURL:[NSURL fileURLWithPath:filename]
                                                        window:nil
                                                    completion:nil];
        return YES;
    }
    NSLog(@"Quiet launch");
    quiet_ = YES;
    if ([filename isEqualToString:[[NSFileManager defaultManager] versionNumberFilename]]) {
        return YES;
    }
    if (filename) {
        // Verify whether filename is a script or a folder
        BOOL isDir;
        [[NSFileManager defaultManager] fileExistsAtPath:filename isDirectory:&isDir];
        iTermController *controller = [iTermController sharedInstance];
        NSMutableDictionary *bookmark = [[[controller defaultBookmark] mutableCopy] autorelease];

        if (isDir) {
            // This setting is an interpolated string but the path should be taken literally.
            bookmark[KEY_WORKING_DIRECTORY] = [iTermExpressionParser directoryForLiteralPath:filename];
            bookmark[KEY_CUSTOM_DIRECTORY] = kProfilePreferenceInitialDirectoryCustomValue;
        } else {
            // escape filename
            filename = [filename stringWithEscapedShellCharactersIncludingNewlines:YES];
            if (filename) {
                NSString *initialText = bookmark[KEY_INITIAL_TEXT];
                if (initialText && ![iTermAdvancedSettingsModel openFileOverridesSendText]) {
                    initialText = [initialText stringByAppendingFormat:@"\n%@; exit", filename];
                } else {
                    initialText = [NSString stringWithFormat:@"%@; exit", filename];
                }

                const iTermWarningSelection selection =
                    [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"OpenFile.ConfirmRun", nil, [NSBundle mainBundle], @"OK to run “%@”?", @"Confirmation prompt before running an opened file; %@ is the filename"), filename]
                                               actions:@[ iTermLocalizedOK(), iTermLocalizedCancel() ]
                                            identifier:@"NoSyncConfirmRunOpenFile"
                                           silenceable:kiTermWarningTypePermanentlySilenceable
                                                window:nil];
                if (selection != kiTermWarningSelection0) {
                    return YES;
                }

                // Escape it again because KEY_INITIAL_TEXT is a swifty string.
                bookmark[KEY_INITIAL_TEXT] = [initialText stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
            }
        }

        PseudoTerminal *windowController = [self terminalToOpenFileIn];
        if (!windowController) {
            bookmark[KEY_DISABLE_AUTO_FRAME] = @YES;
            DLog(@"Disable auto frame. Profile is:\n%@", bookmark);
        }
        RLog(@"application:openFile: launching new session in window %@", windowController);
        iTermOpenStyle style = iTermOpenStyleTab;
        NSInteger stylePreference = [iTermAdvancedSettingsModel newInstanceOpenStyle];
        if (stylePreference >= 0 && stylePreference <= iTermOpenStyleFloatingPane) {
            style = (iTermOpenStyle)stylePreference;
        } else if ([iTermAdvancedSettingsModel openFileInNewWindows]) {
            style = iTermOpenStyleWindow;
        } else if ([iTermAdvancedSettingsModel openFileInSplitPanes]) {
            if ([iTermAdvancedSettingsModel openFileInVerticalSplitPane]) {
                style = iTermOpenStyleVerticalSplit;
            } else {
                style = iTermOpenStyleHorizontalSplit;
            }
        } else {
            style = iTermOpenStyleTab;
        }
        [iTermSessionLauncher launchBookmark:bookmark
                                  inTerminal:windowController
                                       style:style
                                     withURL:nil
                            hotkeyWindowType:iTermHotkeyWindowTypeNone
                                     makeKey:YES
                                 canActivate:YES
                          respectTabbingMode:NO
                                       index:nil
                                     command:nil
                                 makeSession:nil
                              didMakeSession:^(PTYSession *session) {
            PseudoTerminal *term = (id)session.delegate.realParentWindow;
            if (!term) {
                return;
            }
            // If term is a hotkey window, reveal it.
            iTermProfileHotKey *profileHotkey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:term];
            if (!profileHotkey) {
                return;
            }
            RLog(@"application:openFile: revealing hotkey window");
            [[iTermHotKeyController sharedInstance] showWindowForProfileHotKey:profileHotkey url:nil];
        }
                                  completion:nil];
    }
    return YES;
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app
{
    DLog(@"applicationShouldTerminateAfterLastWindowClosed called");
    if (_restorableStateController.restoring) {
        // Don't quit while restoring windows. This can happen if a modal dialog
        // (like the database integrity check timeout alert) is dismissed before
        // any terminal windows have been restored. Issue 12674.
        RLog(@"Not quitting because window restoration is in progress");
        return NO;
    }
    NSArray *terminals = [[iTermController sharedInstance] terminals];
    if (terminals.count > 0) {
        // The last window wasn't really closed, it was just the hotkey window getting ordered out or a window entering fullscreen.
        RLog(@"Not quitting automatically. Terminals are %@", terminals);
        return NO;
    }
    PTYSession *buriedGateway = [[[iTermBuriedSessions sharedInstance] buriedSessions] it_objectPassingTest:^BOOL(PTYSession *session, NSUInteger index, BOOL *stop) {
        return session.isTmuxGateway && session.tmuxController.exitExpected;
    }];
    if (buriedGateway && [iTermPreferences boolForKey:kPreferenceKeyAutoHideTmuxClientSession]) {
        // Closing the last tmux window can detach or kill the session before its %exit has been
        // handled. When it is, the gateway gets unburied into a window, so don't quit out from
        // under it. A gateway that is merely buried (e.g., its windows were hidden) won't come
        // back on its own, so it doesn't count. Issue 12644.
        RLog(@"Not quitting because buried tmux gateway %@ will be restored when tmux exits", buriedGateway);
        return NO;
    }
    if (!userHasInteractedWithAnySession_) {
        DLog(@"applicationShouldTerminateAfterLastWindowClosed - user has not interacted with any session");
        if ([[NSDate date] timeIntervalSinceDate:launchTime_] < [iTermAdvancedSettingsModel minRunningTime]) {
            DLog(@"Returning NO");
            NSLog(@"Not quitting iTerm2 because it ran very briefly and had no user interaction. Set the MinRunningTime float preference to 0 to turn this feature off.");
            return NO;
        }
    }
    quittingBecauseLastWindowClosed_ =
        [iTermPreferences boolForKey:kPreferenceKeyQuitWhenAllWindowsClosed];
    DLog(@"Returning %@ from pref", @(quittingBecauseLastWindowClosed_));
    return quittingBecauseLastWindowClosed_;
}

// User clicked on the dock icon.
- (BOOL)applicationShouldHandleReopen:(NSApplication *)theApplication
                    hasVisibleWindows:(BOOL)flag {
    DLog(@"Dock icon clicked");
    const BOOL result = ![[iTermHotKeyController sharedInstance] dockIconClicked];
    DLog(@"Return %@", @(result));
    return result;
}

- (void)applicationDidChangeScreenParameters:(NSNotification *)aNotification
{
    // Tell location-locked windows to stop trusting their frames right now, not
    // after the delay below. The delay exists because it isn't safe to *act* on a
    // screen change immediately, but macOS does its window shuffling inside it, so
    // waiting to start *distrusting* one would miss the shuffle entirely.
    for (PseudoTerminal *term in [self terminals]) {
        [term locationLockDisplaysDidChange];
    }
    // The screens' -visibleFrame is not updated when this is called. Doing a delayed perform with
    // a delay of 0 is usually, but not always enough. Not that 1 second is always enough either,
    // I suppose, but I don't want to die on this hill.
    [self performSelector:@selector(updateScreenParametersInAllTerminals)
               withObject:nil
               afterDelay:[iTermAdvancedSettingsModel updateScreenParamsDelay]];
}

- (void)didToggleTraditionalFullScreenMode {
    // LOL
    // When you have only one window, and you do windowController.window = something new
    // then it thinks you closed the only window and asks if you want to terminate the
    // app. We run into this problem with compact windows, as other window types are
    // able to simply change the window style without actually replacing the window.
    // This awful hack catches that case. It takes two spins of the runloop because
    // everything is terrible.
    _disableTermination = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            _disableTermination = NO;
        });
    });
    [[iTermPresentationController sharedInstance] update];
}

- (BOOL)systemIsShuttingDown {
    NSAppleEventDescriptor *currentAppleEvent = [[NSAppleEventManager sharedAppleEventManager] currentAppleEvent];
    NSAppleEventDescriptor *reason = [currentAppleEvent attributeDescriptorForKeyword:kEventParamReason];
    switch (reason.typeCodeValue) {
        case kAEShutDown:
        case kAERestart:
        case kAEReallyLogOut:
            return YES;
        default:
            return NO;
    }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSNotification *)theNotification {
    DLog(@"applicationShouldTerminate:");
    NSArray *terminals;
    if (_disableTermination) {
        return NSTerminateCancel;
    }

    // Capture the option-key state for the “Quit and Close All Windows”
    // detection below. We sample it before any modal prompt so a slow user
    // releasing the key doesn’t change the answer.
    const BOOL optionHeldAtQuit = ([NSEvent modifierFlags] & NSEventModifierFlagOption) != 0;

    // Sparkle normally tells us before it quits us for an update (see
    // sparkleWillRestartApp:). These are the two cases where it does not, and
    // we must still save state so nothing is lost across the upgrade. If the
    // user cancels this quit, both flags are put back the way they were.
    const BOOL sparkleRestartingBefore = _sparkleRestarting;
    const BOOL quitInstallsUpdateBefore = _quitInstallsUpdate;
    const BOOL forceSaveStateBefore = iTermRestorableStateController.forceSaveState;
    if (!_sparkleRestarting && [self quitWasRequestedBySparkle]) {
        // Sparkle's agent sent this quit but we never heard the warning. Treat it
        // exactly like a Sparkle restart.
        SLog(@"Quit requested by Sparkle without prior notice; forcing state save");
        [self sparkleWillRestartApp:nil];
    } else if (!_sparkleRestarting && [iTermSoftwareUpdater shared].installPendingOnQuit) {
        // The user chose to install on quit, so this ordinary quit becomes an
        // upgrade. Save state so the next launch restores, but keep the quit
        // confirmation since the user asked to quit. Jobs are killed as on any
        // other quit unless the keepJobsRunningWhenQuitInstallsUpdate advanced
        // setting is on (see shouldLeaveSessionsRunningOnQuit).
        SLog(@"An update will install after this quit; forcing state save");
        [NSApp invalidateRestorableState];
        [[NSApp windows] makeObjectsPerformSelector:@selector(invalidateRestorableState)];
        _quitInstallsUpdate = YES;
        iTermRestorableStateController.forceSaveState = YES;
    }

    terminals = [[iTermController sharedInstance] terminals];
    int numSessions = 0;

    iTermPromptOnCloseReason *reason = [iTermPromptOnCloseReason noReason];
    if (![self systemIsShuttingDown] || ![iTermPreferences boolForKey:kPreferenceKeyNeverBlockSystemShutdown]) {
        for (PseudoTerminal *term in terminals) {
            numSessions += [[term allSessions] count];

            [reason addReason:term.promptOnCloseReason];
        }

        // Display prompt if we need to
        if (!quittingBecauseLastWindowClosed_ &&  // cmd-q
            [iTermPreferences boolForKey:kPreferenceKeyPromptOnQuit]) {  // preference is to prompt on quit cmd
            if (terminals.count > 0) {
                [reason addReason:[iTermPromptOnCloseReason alwaysConfirmQuitPreferenceEnabled]];
            } else if ([iTermPreferences boolForKey:kPreferenceKeyPromptOnQuitEvenIfThereAreNoWindows]) {
                [reason addReason:[iTermPromptOnCloseReason alwaysConfirmQuitPreferenceEvenIfThereAreNoWindowsEnabled]];
            }
        }
        quittingBecauseLastWindowClosed_ = NO;
        if ([iTermPreferences boolForKey:kPreferenceKeyConfirmClosingMultipleTabs] && numSessions > 1) {
            // closing multiple sessions
            [reason addReason:[iTermPromptOnCloseReason closingMultipleSessionsPreferenceEnabled]];
        }
        if ([iTermAdvancedSettingsModel runJobsInServers] &&
            self.sparkleRestarting &&
            [iTermAdvancedSettingsModel restoreWindowContents] &&
            [[iTermController sharedInstance] willRestoreWindowsAtNextLaunch]) {
            // Nothing will be lost so just restart without asking.
            reason = [iTermPromptOnCloseReason noReason];
        }
    }

    if (reason.hasReason) {
        RLog(@"Showing quit alert");
        NSString *message;
        if ([[iTermController sharedInstance] shouldLeaveSessionsRunningOnQuit]) {
            message = NSLocalizedStringWithDefaultValue(@"QuitAlert.SessionsRestored", nil, [NSBundle mainBundle], @"Sessions will be restored automatically when iTerm2 is relaunched.", @"Quit-confirmation message when sessions will be restored on relaunch");
        } else {
            message = NSLocalizedStringWithDefaultValue(@"QuitAlert.AllClosed", nil, [NSBundle mainBundle], @"All sessions will be closed.", @"Quit-confirmation message when all sessions will be closed");
        }
        [NSApp activateIgnoringOtherApps:YES];
        NSAlert *alert = [[[NSAlert alloc] init] autorelease];
        alert.messageText = NSLocalizedStringWithDefaultValue(@"QuitAlert.Title", nil, [NSBundle mainBundle], @"Quit iTerm2?", @"Title of the quit-confirmation alert");
        alert.informativeText = message;
        [alert addButtonWithTitle:iTermLocalizedOK()];
        [alert addButtonWithTitle:iTermLocalizedCancel()];
        iTermDisclosableView *accessory = [[iTermDisclosableView alloc] initWithFrame:NSZeroRect
                                                                               prompt:NSLocalizedStringWithDefaultValue(@"QuitAlert.WhyPrompt", nil, [NSBundle mainBundle], @"Why am I being prompted?", @"Disclosure prompt asking why the quit confirmation appears")
                                                                              message:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"QuitAlert.PromptReason", nil, [NSBundle mainBundle], @"You are being prompted because:\n\n%@", @"Explains why the quit confirmation is shown; %@ is the reason"),
                                                                                       reason.message]];
        iTermAccessoryViewUnfucker *unfucker = [[iTermAccessoryViewUnfucker alloc] initWithView:accessory];
        accessory.frame = NSMakeRect(0, 0, accessory.intrinsicContentSize.width, accessory.intrinsicContentSize.height);
        accessory.requestLayout = ^{
            [unfucker layout];
            [alert layout];
            [alert layout];
        };
        [unfucker layout];
        alert.accessoryView = unfucker;
        [alert layout];
        if ([alert runModal] != NSAlertFirstButtonReturn) {
            RLog(@"User declined to quit");
            // Undo anything the Sparkle checks above did, or the next ordinary
            // quit would skip this confirmation and force a state save.
            _sparkleRestarting = sparkleRestartingBefore;
            _quitInstallsUpdate = quitInstallsUpdateBefore;
            if (iTermRestorableStateController.forceSaveState != forceSaveStateBefore) {
                iTermRestorableStateController.forceSaveState = forceSaveStateBefore;
            }
            return NSTerminateCancel;
        }
    }

    // The option-modified Quit menu item (“Quit and Close All Windows”) has no
    // dedicated selector — AppKit reads modifier flags at click time. Detect
    // it ourselves and only treat option as a request to discard when the
    // standing window-restoration pref would otherwise force save; when the
    // pref is off, the option-modified item is “Quit and Keep Windows”, which
    // we must not interpret as discard. We commit the flag here, past the
    // confirmation prompt, so a canceled quit does not leave it set.
    if (optionHeldAtQuit &&
        [[iTermUserDefaults userDefaults] boolForKey:@"NSQuitAlwaysKeepsWindows"] &&
        ![self systemIsShuttingDown]) {
        RLog(@"Option held on user-initiated quit; force discarding saved state.");
        iTermRestorableStateController.forceDiscardState = YES;
    }

    // Closing sessions below hangs up their jobs, and hooks those jobs run on the way out (such as
    // Claude Code's SessionEnd hook running it2) try to reach the API. A client that gets in now
    // goes on to request a cookie over AppleScript, and if that Apple event arrives after this
    // process has exited it relaunches iTerm2 mid-quit. During a logout or restart, that
    // short-lived instance is then quit by loginwindow and its empty window list replaces the saved
    // state, so nothing is restored at the next login. Refusing new connections makes those
    // clients fail fast instead. Existing connections are unaffected.
    [iTermAPIHelper stopAcceptingConnections];

    // Ensure [iTermController dealloc] is called before prefs are saved
    [[iTermModifierRemapper sharedInstance] setRemapModifiers:NO];

    // Prevent sessions from making their termination undoable since we're quitting.
    [[iTermController sharedInstance] setApplicationIsQuitting:YES];

    if ([iTermAdvancedSettingsModel runJobsInServers]) {
        // Restorable sessions must be killed or they'll auto-restore as orphans on the next start.
        // If jobs aren't run in servers, they'll just die normally.
        [[iTermController sharedInstance] killRestorableSessions];
    }
    // Stop sessions whose closing could still be undone, archiving them if
    // their profiles say to.
    [[iTermController sharedInstance] hardStopRestorableSessions];

    // Last chance before windows get closed.
    DLog(@"Post applicationWillTerminate which triggers saving restorable state.");
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermApplicationWillTerminate object:nil];

    // This causes all windows to be closed and all sessions to be terminated.
    DLog(@"Will release shared instance");
    [iTermController releaseSharedInstance];

    // Record that this process is exiting cleanly so the next launch can
    // distinguish a post-crash cold start (where the SQLite integrity check
    // may take a long time) from a normal one.
    [iTermUserDefaults markShutdownAsClean];

    // save preferences
    [[iTermUserDefaults userDefaults] synchronize];
    if (![[iTermRemotePreferences sharedInstance] customFolderChanged]) {
        [[iTermRemotePreferences sharedInstance] applicationWillTerminate];
    }

    DLog(@"applicationShouldTerminate returning Now");
    return NSTerminateNow;
}

- (void)applicationWillTerminate:(NSNotification *)aNotification {
    RLog(@"applicationWillTerminate called");
    [iTermController releaseSharedInstance];
    [[iTermModifierRemapper sharedInstance] setRemapModifiers:NO];
    DLog(@"applicationWillTerminate returning");
    TurnOffDebugLoggingSilently();
    [iTermUserDefaults setIgnoreSystemWindowRestoration:[iTermAdvancedSettingsModel useRestorableStateController]];
}

- (BOOL)applicationOpenUntitledFile:(NSApplication *)theApplication {
    DLog(@"Open untitled file");
    if ([iTermRestorableStateController shouldIgnoreOpenUntitledFile] &&
        _restorableStateController.numberOfWindowsRestored > 0) {
        RLog(@"Already restored one of our own windows so not opening an untitled file during window state restoration.");
        return NO;
    }
    if ([self isAppleScriptTestApp]) {
        DLog(@"Nope, am applescript test app");
        // Don't want to do this for applescript testing so we have a blank slate.
        return NO;
    }
    RLog(@"finishedLaunching=%@ openArrangementAtStartup=%@ openNoWindowsAtStartup=%@ alwaysOpenWindowAtStartup=%@",
         @(finishedLaunching_),
         @([iTermPreferences boolForKey:kPreferenceKeyOpenArrangementAtStartup]),
         @([iTermPreferences boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]),
         @([iTermPreferences boolForKey:kPreferenceKeyAlwaysOpenWindowAtStartup]));

    if (![iTermAdvancedSettingsModel openUntitledFile]) {
        DLog(@"Opening untitled files is disabled");
        return NO;
    }
    [_untitledWindowStateMachine maybeOpenUntitledFile];
    return YES;
}

- (void)willRestoreWindow {
    [_untitledWindowStateMachine didRestoreSomeWindows];
}

- (NSMenu *)applicationDockMenu:(NSApplication *)sender {
    NSMenu* aMenu = [[NSMenu alloc] initWithTitle: @"Dock Menu"];

    [aMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"DockMenu.NewWindowDefaultProfile", nil, [NSBundle mainBundle], @"New Window (Default Profile)", @"Dock menu item to open a new window with the default profile")
                     action:@selector(newWindow:)
              keyEquivalent:@""];
    [aMenu addItem:[NSMenuItem separatorItem]];
    [self newSessionMenu:aMenu
                   title:NSLocalizedStringWithDefaultValue(@"DockMenu.NewWindow", nil, [NSBundle mainBundle], @"New Window…", @"Dock menu item to open a new window")
                selector:@selector(newSessionInWindowAtIndex:)
         openAllSelector:@selector(newSessionsInNewWindow:)];
    [self newSessionMenu:aMenu
                   title:NSLocalizedStringWithDefaultValue(@"DockMenu.NewTab", nil, [NSBundle mainBundle], @"New Tab…", @"Dock menu item to open a new tab")
                selector:@selector(newSessionInTabAtIndex:)
         openAllSelector:@selector(newSessionsInWindow:)];
    [self addArrangementsToDockMenu:aMenu];

    return ([aMenu autorelease]);
}

- (void)applicationWillBecomeActive:(NSNotification *)aNotification {
    DLog(@"******** Become Active\n%@", [NSThread callStackSymbols]);
}

- (void)application:(NSApplication *)app willEncodeRestorableState:(NSCoder *)coder {
    // ********
    // * NOTE *
    // ********
    // If you change this also change -restorableStateEncoderAppStateWithEncoder.
    if ([iTermApplicationDelegate isCompareRenderingMode]) {
        DLog(@"Skip encoding restorable state in compare-rendering mode");
        return;
    }
    if ([iTermAdvancedSettingsModel storeStateInSqlite]) {
        DLog(@"Using sqlite-based restoration so not saving anything.");
        return;
    }
    DLog(@"app encoding restorable state");
    NSTimeInterval start = [NSDate timeIntervalSinceReferenceDate];
    [coder encodeObject:ScreenCharEncodedRestorableState() forKey:kScreenCharRestorableStateKey];
    [coder encodeObject:[[iTermURLStore sharedInstance] dictionaryValue] forKey:kURLStoreRestorableStateKey];
    [coder encodeObject:PortholeRegistry.instance.dictionaryValue forKey:kPortholeRestorableStateKey];

    [[iTermHotKeyController sharedInstance] saveHotkeyWindowStates];

    NSArray *hotkeyWindowsStates = [[iTermHotKeyController sharedInstance] restorableStates];
    if (hotkeyWindowsStates) {
        [coder encodeObject:hotkeyWindowsStates
                     forKey:kHotkeyWindowsRestorableStates];
    }

    if ([[[iTermBuriedSessions sharedInstance] buriedSessions] count]) {
        [coder encodeObject:[[iTermBuriedSessions sharedInstance] restorableState] forKey:iTermBuriedSessionState];
    }
    NSArray<NSDictionary *> *undoCloseState = [[iTermController sharedInstance] undoCloseRestorableState];
    if (undoCloseState.count) {
        [coder encodeObject:undoCloseState forKey:iTermUndoCloseState];
    }
    [coder encodeObject:@([iTermFocusOrder sharedInstance].highWaterMark)
                 forKey:kSessionActivityCounterKey];
    DLog(@"Time to save app restorable state: %@",
         @([NSDate timeIntervalSinceReferenceDate] - start));
}

- (void)application:(NSApplication *)app didDecodeRestorableState:(NSCoder *)coder {
    DLog(@"application:didDecodeRestorableState: starting");
    if ([iTermApplicationDelegate isCompareRenderingMode]) {
        DLog(@"Skip decoding restorable state in compare-rendering mode");
        return;
    }
    if ([iTermAdvancedSettingsModel storeStateInSqlite]) {
        DLog(@"Using sqlite-based restoration so not restoring anything.");
        return;
    }
    if (self.isAppleScriptTestApp) {
        DLog(@"Is applescript test app");
        return;
    }
    NSDictionary *screenCharState = [coder decodeObjectForKey:kScreenCharRestorableStateKey];
    if (screenCharState) {
        ScreenCharDecodeRestorableState(screenCharState);
    }

    NSDictionary *portholeState = [coder decodeObjectForKey:kPortholeRestorableStateKey];
    if ([NSDictionary castFrom:portholeState]) {
        [PortholeRegistry.instance load:portholeState];
    }

    NSDictionary *urlStoreState = [coder decodeObjectForKey:kURLStoreRestorableStateKey];
    if (urlStoreState) {
        [[iTermURLStore sharedInstance] loadFromDictionary:urlStoreState];
    }

    NSArray *hotkeyWindowsStates = nil;
    NSDictionary *legacyState = nil;
    hotkeyWindowsStates = [coder decodeObjectForKey:kHotkeyWindowsRestorableStates];
    if (hotkeyWindowsStates) {
        // We have to create the hotkey window now because we need to attach to servers before
        // launch finishes; otherwise any running hotkey window jobs will be treated as orphans.
        const NSInteger count = [[iTermHotKeyController sharedInstance] createHiddenWindowsFromRestorableStates:hotkeyWindowsStates];
        if (count > 0 && ![iTermPreferences boolForKey:kPreferenceKeyAlwaysOpenWindowAtStartup]) {
            [_untitledWindowStateMachine didRestoreSomeWindows];
        }
    }

    _buriedSessionsState = [[coder decodeObjectForKey:iTermBuriedSessionState] retain];
    // Hand these over right away so a save made before windows finish
    // restoring includes them. Their tabs are looked up on undo.
    [[iTermController sharedInstance] restoreUndoCloseFromState:[NSArray castFrom:[coder decodeObjectForKey:iTermUndoCloseState]]];
    if (finishedLaunching_) {
        [self restoreBuriedSessionsState];
    }
    NSNumber *sessionActivityCounter = [NSNumber castFrom:[coder decodeObjectForKey:kSessionActivityCounterKey]];
    if (sessionActivityCounter) {
        [[iTermFocusOrder sharedInstance] ratchetToValue:sessionActivityCounter.integerValue];
    }
    if ([iTermAdvancedSettingsModel logRestorableStateSize]) {
        NSDictionary *dict = @{ kScreenCharRestorableStateKey: screenCharState ?: @{},
                                kPortholeRestorableStateKey: portholeState ?: @{},
                                kURLStoreRestorableStateKey: urlStoreState ?: @{},
                                kHotkeyWindowsRestorableStates: hotkeyWindowsStates ?: @[],
                                kHotkeyWindowRestorableState: legacyState ?: @{},
                                iTermBuriedSessionState: _buriedSessionsState ?: @[] };
        NSString *log = [dict sizeInfo];
        [log writeToFile:[NSString stringWithFormat:@"/tmp/statesize.app-%p.txt", self] atomically:NO encoding:NSUTF8StringEncoding error:nil];
    }
    DLog(@"application:didDecodeRestorableState: finished");
}

- (void)saveRestorableState {
    [_restorableStateController saveRestorableState];
}

- (void)applicationDidResignActive:(NSNotification *)aNotification {
    DLog(@"******** Resign Active\n%@", [NSThread callStackSymbols]);
    [_restorableStateController saveRestorableState];
    [iTermUserDefaults setIgnoreSystemWindowRestoration:[iTermAdvancedSettingsModel useRestorableStateController]];
}

- (void)applicationWillResignActive:(NSNotification *)notification {
    DLog(@"Application will resign active.");
}

- (void)applicationWillHide:(NSNotification *)aNotification {
    for (NSWindow *aWindow in [[NSApplication sharedApplication] windows]) {
        [self hideToolTipsInView:[aWindow contentView]];
    }
}

- (void)applicationDidBecomeActive:(NSNotification *)aNotification {
    DLog(@"Application did become active. Key window is %@", NSApp.keyWindow);
    DLog(@"Ordered windows are\n%@", NSApp.orderedWindows);

    hasBecomeActive = YES;
    [self hideStuckToolTips];
    iTermPreciseTimerClearLogs();
}

void TurnOnDebugLoggingAutomatically(void) {
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
      static NSString *const iTermDisableDebugLoggingNotificationName = @"iTermDisableDebugLoggingNotificationName";
        [[NSNotificationCenter defaultCenter] addObserverForName:iTermDisableDebugLoggingNotificationName object:nil queue:nil usingBlock:^(NSNotification * _Nonnull note) {
            TurnOffDebugLoggingSilently();
            [[iTermUserDefaults userDefaults] setBool:NO forKey:@"StartDebugLoggingAutomatically"];
        }];
      [[iTermNotificationController sharedInstance] postNotificationWithTitle:NSLocalizedStringWithDefaultValue(@"DebugLogging.OnTitle", nil, [NSBundle mainBundle], @"Debug logging turned on", @"Notification title when debug logging is enabled")
                                                                       detail:NSLocalizedStringWithDefaultValue(@"DebugLogging.OnDetail", nil, [NSBundle mainBundle], @"You may notice worse performance while debug logging is on.", @"Notification detail warning of reduced performance while debug logging is on")
                                                     callbackNotificationName:iTermDisableDebugLoggingNotificationName
                                                 callbackNotificationUserInfo:@{}
                                                            actionButtonTitle:NSLocalizedStringWithDefaultValue(@"DebugLogging.Disable", nil, [NSBundle mainBundle], @"Disable", @"Notification action button to disable debug logging")];
      TurnOnDebugLoggingSilently();
  });
}

- (void)applicationWillFinishLaunching:(NSNotification *)aNotification {
    DLog(@"Begin");
    [iTermTestHostActivation install];
    // Parallel test runs start several test hosts with the same suite on purpose. The modal warning
    // about another instance would stall each one after the first.
    if (![NSApp isRunningUnitTests]) {
        [iTermInstanceLock resolveConflictIfNeeded];
    }
    [iTermSoftwareUpdater shared].delegate = self;
    [[iTermApplication sharedApplication] updateAppearance];
    _userDefaultsObserver = [[iTermUserDefaultsObserver alloc] init];
    [_userDefaultsObserver observeKey:kPreferenceKeyTabStyle block:^{
        [[iTermApplication sharedApplication] updateAppearance];
        [[NSNotificationCenter defaultCenter] postNotificationName:kRefreshTerminalNotification
                                                            object:nil
                                                          userInfo:nil];
    }];
    if ([iTermUserDefaults importPath]) {
        [iTerm2ImportExport finishImporting];
        assert(NO);
    }
    if (![iTermAdvancedSettingsModel saveProfilesToRecentDocuments]) {
        [_removeRecentProfilesFromDockMenuItem.menu removeItem:_removeRecentProfilesFromDockMenuItem];
        [ProfileDocument removeAllRecents];
    }
    [iTermMenuBarObserver sharedInstance];
    // Cleanly crash on uncaught exceptions, such as during actions.
    [[iTermUserDefaults userDefaults] registerDefaults:@{ @"NSApplicationCrashOnExceptions": @YES }];

    [iTermLaunchExperienceController applicationWillFinishLaunching];

    // Populate the user-shell cache off the main thread so the first
    // synchronous +[iTermOpenDirectory userShell] call doesn't block on
    // opendirectoryd.
    [iTermOpenDirectory prime];

    // Start automatic debug logging if it's enabled.
    if ([iTermAdvancedSettingsModel startDebugLoggingAutomatically]) {
        TurnOnDebugLoggingAutomatically();
    }
    DLog(@"applicationWillFinishLaunching:");

    _globalScopeController = [[iTermGlobalScopeController alloc] init];

    DLog(@"registerBuiltInFunctions");
    [PTYSession registerBuiltInFunctions];
    DLog(@"registerBuiltInFunctions");
    [PTYTab registerBuiltInFunctions];
    DLog(@"registerStandardFunctions");
    [iTermBuiltInFunctions registerStandardFunctions];
    [iTermClippingsGutterPanelRegistration register];
    [iTermInlineChatGutterPanelRegistration register];

    DLog(@"migrateApplicationSupportDirectoryIfNeeded");
    [iTermMigrationHelper migrateApplicationSupportDirectoryIfNeeded];
    DLog(@"migrate OpenAI key");
    [iTermMigrationHelper migrateOpenAIKeyIfNeeded];
    DLog(@"buildScriptMenu");
    [self buildScriptMenu:nil];

    // Fix up various user defaults settings.
    DLog(@"initializeUserDefaults");
    [iTermPreferences initializeUserDefaults];
    DLog(@"performMigrations");
    [iTermUserDefaults performMigrations];
    // Must run before the user can change the AI safety check setting, or a
    // fresh choice would be mistaken for a 3.6 setting and undone.
    DLog(@"migrateAISafetyCheckProviderIfNeeded");
    [iTermMigrationHelper migrateAISafetyCheckProviderIfNeeded];

    // Enable restoring windows to their original Spaces if needed.
    // This has to happen after -initializeUserDefaults and before this method returns.
    const BOOL restoreWorkspaceForUpdate = [[iTermUserDefaults userDefaults] boolForKey:@"NoSyncWindowRestoresWorkspaceAtLaunch"];
    const BOOL restoreWorkspace = (restoreWorkspaceForUpdate ||
                                   [iTermPreferences boolForKey:kPreferenceKeyRestoreWindowsToSameSpaces]);
    [iTermSpacesRestorationNotice applicationWillRestoreWindowsForcedByUpdate:restoreWorkspaceForUpdate];
    if (restoreWorkspace) {
        DLog(@"Set NSWindowRestoresWorkspaceAtLaunch=YES");
        // Based on https://chromium.googlesource.com/chromium/src/+/refs/heads/main/chrome/browser/chrome_browser_main_mac.mm#128:
        // Windows don't go back to their original workspaces, except on restart. When Sparkle
        // upgrades, treat it like a system restart.
        [[iTermUserDefaults userDefaults] registerDefaults:@{ @"NSWindowRestoresWorkspaceAtLaunch": @YES }];
    }

    // This sets up bonjour and migrates bookmarks if needed.
    DLog(@"Make ITAddressBookMgr");
    [ITAddressBookMgr sharedInstance];

    // Probe the local network to surface the permission prompt if macOS hasn't recorded a
    // decision yet. This is needed because macOS doesn't show the permission prompt until the
    // app actually accesses the local network. Without this, users may find that commands like
    // `ping 10.0.0.1` fail with "No route to host" until they reboot. Probing every launch is
    // silent once a decision exists and lets us recover after a TCC reset or OS upgrade (issue
    // 12956). Not for a unit test host: it needs no local network, and the prompt would sit
    // unanswered on a machine running tests unattended.
    if (![NSApp isRunningUnitTests]) {
        DLog(@"Prompt for local network permission");
        [[iTermLocalNetworkPermissionPrompter shared] prompt];
    }

    // Bookmarks must be loaded for this to work since it needs to know if the hotkey's profile
    // exists.
    DLog(@"updateProcessType");
    [self updateProcessType];

    DLog(@"iTermToolbeltView populateMenu");
    [iTermToolbeltView populateMenu:toolbeltMenu];

    // Start tracking windows entering/exiting full screen.
    DLog(@"Make iTermFullScreenWindowManager");
    [iTermFullScreenWindowManager sharedInstance];

    DLog(@"complainIfNightlyBuildIsTooOld");
    [self complainIfNightlyBuildIsTooOld];

    DLog(@"Add observers");
    [iTermLoggingHelper observeNotificationsWithHandler:^(NSString * _Nonnull guid) {
        [iTermSettingsRouter revealSettingWithKey:KEY_AUTOLOG
                                inProfileWithGuid:guid
                                          makeKey:NO];
    }];

    if ([iTermPreferences boolForKey:kPreferenceKeyOpenArrangementAtStartup] ||
        [iTermPreferences boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]) {
        DLog(@"disableInitialUntitledWindow");
        [_untitledWindowStateMachine disableInitialUntitledWindow];
    }

    NSError *error = nil;
    DLog(@"Start iTermSecretServer");
    [[iTermSecretServer instance] listenAndReturnError:&error];
    if (error) {
        RLog(@"Secret server failed to start: %@", error);
    }

    DLog(@"willFinishLaunching");
    if (_restorableStateController) {
        // The system doesn't tell us when it's done invoking NSWindowRestoration calls. My guess
        // is that it's a spin after applicationWillFinishLaunching. We care because we won't make
        // the database writable until we know we don't need to use old records any more.
        dispatch_async(dispatch_get_main_queue(), ^{
            [self restoreWindows];
        });
    } else {
        [_untitledWindowStateMachine didFinishRestoringWindows];
    }

    [[iTermInputSourceForcer sharedInstance] begin];
}

- (void)restoreWindows {
    DLog(@"restoreWindows");
    [_restorableStateController restoreWindowsWithCompletion:^{
        RLog(@"Window restoration is totally complete");
        [_untitledWindowStateMachine didFinishRestoringWindows];
        ScreenCharGarbageCollectImages();
        [[WorkgroupRestorationCoordinator sharedInstance] reconstructReadyAnchors];
        _windowRestorationFinished = YES;
        [self maybeReportSessionRestorationComplete];
    }];
}

- (void)turnOffMetalCaptureEnabledIfNeeded {
    NSString *key = @"MetalCaptureEnabledDate";
    NSNumber *n = [[iTermUserDefaults userDefaults] objectForKey:key];
    if (!n) {
        return;
    }
    if (n.doubleValue < [NSDate timeIntervalSinceReferenceDate]) {
        [[iTermUserDefaults userDefaults] setBool:NO forKey:@"MetalCaptureEnabled"];
        [[iTermUserDefaults userDefaults] removeObjectForKey:key];
    }
}

- (NSString *)parseCommandFromArguments {
    NSArray *arguments = [[NSProcessInfo processInfo] arguments];
    NSString *commandPrefix = @"--command=";

    for (NSString *arg in arguments) {
        if ([arg hasPrefix:commandPrefix]) {
            return [arg substringFromIndex:[commandPrefix length]];
        }
    }

    return nil;
}

- (NSString *)parseCompareRenderingFromArguments {
    NSArray *arguments = [[NSProcessInfo processInfo] arguments];
    for (NSInteger i = 0; i + 1 < arguments.count; i++) {
        if ([arguments[i] isEqualToString:@"-compare-rendering"]) {
            return arguments[i + 1];
        }
    }
    return nil;
}

- (NSInteger)parseIntegerArgument:(NSString *)name defaultValue:(NSInteger)defaultValue {
    NSArray *arguments = [[NSProcessInfo processInfo] arguments];
    for (NSInteger i = 0; i + 1 < arguments.count; i++) {
        if ([arguments[i] isEqualToString:name]) {
            return [arguments[i + 1] integerValue];
        }
    }
    return defaultValue;
}

- (void)applicationDidFinishLaunching:(NSNotification *)aNotification {
    // First, while the launch's open-application Apple event is current and before anything
    // here can run a modal loop.
    [iTermSpacesRestorationNotice applicationDidFinishLaunching];
    [iTermMacOS13RequirementNotice maybeShow];
    DLog(@"didFinishLaunching");

    // When running an isolated instance via -suite, overlay the suite name on
    // the dock icon so it's obvious which instance this dock icon belongs to.
    [iTermSuiteDockTileView configureDockTileIfNeeded];
    [[iTermFlowControlMonitor instance] start];

    // Record whether the previous shutdown ran to completion. +lastShutdownWasClean
    // returns NO if the process was killed (e.g. SIGKILL by the logout/reboot
    // watchdog) before +markShutdownAsClean ran at the end of
    // applicationShouldTerminate:. This is the key data point for diagnosing lost
    // windows after a reboot: an unclean shutdown means the terminate-time
    // restorable-state save never finished, so restore falls back to an older
    // snapshot. Logged via RLog so it lands in any debug log made on this launch,
    // even without debug logging having been enabled during the prior session.
    RLog(@"Previous shutdown was clean: %@", [iTermUserDefaults lastShutdownWasClean] ? @"YES" : @"NO");

    // Test-only: if launched with the purge flag, wipe the app's data-protection
    // keychain items and quit BEFORE any keychain read. Gated to Development builds via
    // ITERM_DEBUG (defined only in the Development configuration), so the call does not
    // exist at all in Beta/Nightly/Deployment. See `make purge-keychain-test`.
#ifdef ITERM_DEBUG
    [iTermKeychainTestSupport handlePurgeLaunchFlagIfPresent];
#endif

    [iTermLaunchExperienceController applicationDidFinishLaunching];
    // Seed the dynamic Ollama model cache from disk so a chat pinned to a
    // discovered tag resolves synchronously at launch instead of falling through
    // to the global default provider while /api/tags is fetched.
    [[iTermOllamaModelCache shared] loadPersistedModels];
    [[iTermLaunchServices sharedInstance] registerForiTerm2Scheme];
    // Once a day at most, check for a newer uv (silently replace it) and refresh the
    // iterm2 module in provisioned basic-script venvs. A no-op until uv is installed.
    // Skipped under unit tests to avoid network access.
    if (![NSApp isRunningUnitTests]) {
        [[iTermUvProvisioner shared] performPeriodicUpgradeCheck];
        // Reclaim orphaned ~90 MB uv install temps left by a crash mid-install.
        [[iTermUvProvisioner shared] sweepOrphanedInstallTemps];
    }
    // Skip the Companion launch hooks under unit tests. They read
    // keychain-backed pairing material at launch, and a locked login keychain
    // turns that read into a modal unlock prompt that hangs an unattended test
    // run ("test runner hung before establishing connection"). A test host has
    // no paired device, so none of this is needed there.
    if (![NSApp isRunningUnitTests]) {
        // Re-arm any AI-chat timers persisted before this launch so a timer whose
        // deadline passed while iTerm2 was quit (e.g. across a Sparkle upgrade)
        // still fires without the user reopening the chat. A no-op when no chat
        // has a timer.
        [iTermChatTimerLaunch rearmPersistedTimers];
        // If a companion device is paired, quietly listen so it can reconnect.
        [[iTermCompanionPairingController shared] resumePairedListeningIfNeeded];
        // If the pairing is half-present (pid persisted but keychain credentials
        // missing, e.g. after a rebuild/reinstall), tell the user to re-pair instead
        // of failing every relay park silently.
        [[iTermCompanionPairingController shared] promptToRepairIfPairingIncompleteIfNeeded];
        // Surface paired-device presence (menu bar status item + connect toast).
        [[iTermCompanionPresenceController shared] start];
    }
    // Give the Companion Device Settings menu item its glyph and hide it when
    // the feature is disabled; keep it in sync if the setting changes.
    [self updateCompanionMenuItem];
    [[iTermAIMenuItemVisibilityController shared] start];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateCompanionMenuItem)
                                                 name:iTermAdvancedSettingsDidChange
                                               object:nil];
    if (IsTouchBarAvailable()) {
        NSApp.automaticCustomizeTouchBarMenuItemEnabled = YES;
    }

    if ([iTermAdvancedSettingsModel disableAppNap]) {
        [[NSProcessInfo processInfo] setAutomaticTerminationSupportEnabled:YES];
        [[NSProcessInfo processInfo] disableAutomaticTermination:@"User Preference"];
        _appNapStoppingActivity =
                [[[NSProcessInfo processInfo] beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                                reason:@"User Preference"] retain];
    }
    [self turnOffMetalCaptureEnabledIfNeeded];
    [iTermFontPanel makeDefault];

    // Start the sleep-prevention coordinator. Its initializer seeds itself from existing
    // sessions and begins observing lifecycle/power/settings changes; recompute once more
    // now that launch is essentially complete.
    [[iTermSleepPreventionCoordinator instance] recompute];

    finishedLaunching_ = YES;
    // Create the app support directory
    [self createVersionFile];

    // Refresh the AI model catalog in the background (rate-limited to once per
    // day). New models take effect on the next launch.
    [[iTermAIModelCatalogUpdater instance] performPeriodicCheck];

    // Prevent the input manager from swallowing control-q. See explanation here:
    // https://web.archive.org/web/20111102073237/https://b4winckler.wordpress.com/2009/07/19/coercing-the-cocoa-text-system
    CFPreferencesSetAppValue(CFSTR("NSQuotedKeystrokeBinding"),
                             CFSTR(""),
                             kCFPreferencesCurrentApplication);
    // This is off by default, but would wreak havoc if set globally.
    CFPreferencesSetAppValue(CFSTR("NSRepeatCountBinding"),
                             CFSTR(""),
                             kCFPreferencesCurrentApplication);

    // Ensure hotkeys are registered.
    [iTermAppHotKeyProvider sharedInstance];
    (void)[iTermOpenQuicklyHotKeyProvider sharedInstance];
    [iTermHotKeyProfileBindingController sharedInstance];

    if ([[iTermModifierRemapper sharedInstance] isAnyModifierRemapped]) {
        // Use a brief delay so windows have a chance to open before the dialog is shown.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if ([[iTermModifierRemapper sharedInstance] isAnyModifierRemapped]) {
              [[iTermModifierRemapper sharedInstance] setRemapModifiers:YES];
            }
        });
    }
    [self updateRestoreWindowArrangementsMenu:windowArrangements_ asTabs:NO fromDock:NO];
    [self updateRestoreWindowArrangementsMenu:windowArrangementsAsTabs_ asTabs:YES fromDock:NO];

    // register for services
    [NSApp registerServicesMenuSendTypes:@[ NSPasteboardTypeString ]
                             returnTypes:@[ NSPasteboardTypeFileURL,
                                            NSPasteboardTypeString ]];
    // Register our services provider. Registration must happen only when we're
    // ready to accept requests, so I do it after a spin of the runloop.
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSApp setServicesProvider:[[[iTermServiceProvider alloc] init] autorelease]];
    });

    // Sometimes, open untitled doc isn't called in Lion. We need to give application:openFile:
    // a chance to run because a "special" filename cancels performStartupActivities.
    [self checkForQuietMode];
    [self performSelector:@selector(performStartupActivities)
               withObject:nil
               afterDelay:0];

    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(workspaceSessionDidBecomeActive:)
                                                               name:NSWorkspaceSessionDidBecomeActiveNotification
                                                             object:nil];

    [[[NSWorkspace sharedWorkspace] notificationCenter] addObserver:self
                                                           selector:@selector(workspaceSessionDidResignActive:)
                                                               name:NSWorkspaceSessionDidResignActiveNotification
                                                             object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(sparkleWillRestartApp:)
                                                 name:SUUpdaterWillRestartNotification
                                               object:nil];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(processTypeDidChange:)
                                                 name:iTermProcessTypeDidChangeNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(dynamicToolsDidChange:)
                                                 name:kDynamicToolsDidChange
                                               object:nil];

    if ([iTermAdvancedSettingsModel runJobsInServers] &&
        !self.isAppleScriptTestApp) {
        DLog(@"Set post-retoration completion block from appDidFinishLaunching");
        [PseudoTerminalRestorer setPostRestorationCompletionBlock:^{
            RLog(@"Running post-retoration completion block from appDidFinishLaunching");
            [self restoreBuriedSessionsState];
            [[WorkgroupRestorationCoordinator sharedInstance] reconstructReadyAnchors];
            if ([[iTermController sharedInstance] numberOfDecodesPending] == 0) {
                _orphansAdopted = YES;
                [[iTermOrphanServerAdopter sharedInstance] openWindowWithOrphansWithCompletion:nil];
                _postRestorationStepsFinished = YES;
                [self maybeReportSessionRestorationComplete];
                // Like orphaned job servers, remote panes no restored session claims.
                [[iTermFramerPaneStrandedFinder sharedInstance] restorationDidSettle];
            } else {
                [[NSNotificationCenter defaultCenter] addObserver:self
                                                         selector:@selector(itermDidDecodeWindowRestorableState:)
                                                             name:iTermDidDecodeWindowRestorableStateNotification
                                                           object:nil];
            }
        }];
    } else {
        [self restoreBuriedSessionsState];
        [[WorkgroupRestorationCoordinator sharedInstance] reconstructReadyAnchors];
        [[iTermFramerPaneStrandedFinder sharedInstance] restorationDidSettle];
        if (_restorableStateController) {
            [PseudoTerminalRestorer setPostRestorationCompletionBlock:^{
                _postRestorationStepsFinished = YES;
                [self maybeReportSessionRestorationComplete];
            }];
        }
    }
    if (!_restorableStateController) {
        // Without our restorable state controller (unit tests, or the advanced
        // setting that uses system window restoration) there is no completion
        // signal to wait for, so don't hold up AI chat watchers. With system
        // restoration a watch whose session is restored later can still be
        // dropped; that mode is not otherwise supported here.
        [self reportSessionRestorationComplete];
    }
    if ([iTermAPIHelper isEnabled]) {
        [iTermAPIHelper sharedInstance];  // starts the server. Won't ask the user since it's enabled.
    }
    // This causes it to enable secure keyboard entry if needed.
    [iTermSecureKeyboardEntryController sharedInstance];
    [iTermUserDefaults setIgnoreSystemWindowRestoration:[iTermAdvancedSettingsModel useRestorableStateController]];

    NSString *command = [self parseCommandFromArguments];
    if (command) {
        NSString *fullCommand = [NSString stringWithFormat:@"/usr/bin/login -fpq %@ %@ -c %@",
                                 [NSUserName() stringWithBackslashEscapedShellCharactersIncludingNewlines:YES],
                                 [iTermOpenDirectory userShell] ?: @"/bin/zsh",
                                 [command stringWithBackslashEscapedShellCharactersIncludingNewlines:YES]];
        [[iTermController sharedInstance] openWindow:YES
                                             command:fullCommand
                                         initialText:nil
                                           directory:nil
                                            hostname:nil
                                            username:nil];
    }

    [self registerMenuTips];
    // Seed the cached "are hooks installed" / "are triggers
    // installed" flags from disk once at launch so validateMenuItem
    // (called constantly) can read user defaults instead of re-
    // walking ~/.claude/settings.json or every profile's trigger list.
    [iTermClaudeCodeOnboarding reconcileHooksCache];
    // Backfill the leader-only flag on existing Claude Code Exit Workgroup
    // triggers for users upgrading from a build that predates it. Runs before
    // reconcileTriggersCache so the cached "triggers installed" flag reflects
    // the migrated (now-flagged) state this launch rather than next launch.
    [iTermClaudeCodeOnboarding migrateExitTriggersToLeaderOnlyIfNeeded];
    [iTermClaudeCodeOnboarding reconcileTriggersCache];
    // A tmux profile created later gets the triggers if they are installed elsewhere.
    [iTermClaudeCodeOnboarding observeTmuxProfileCreation];
    [iTermClaudeCodeOnboarding setUpBrowserNavigation];
    [WorkgroupBrowserNavigationSheetController installClaudeCodePresenter];

    // Sticky claudeCodeIntegrationCompleted flag was added after
    // 3.7.0beta1/beta2 shipped; users who installed the
    // integration on those releases need their flag backfilled so
    // the broken-install prompt can detect their case. Must run
    // before the health monitor starts: HealthMonitor.start()
    // calls replayCurrentState, which can synchronously evaluate
    // restored claude sessions and burn the one-shot hasEvaluated
    // flag with completed=false — leaving migration users (the
    // entire migration audience) unprompted for the session.
    [iTermClaudeCodeOnboarding migrateIntegrationCompletedFlagIfNeeded];

    // ~/.claude/settings.json hooks reference a stable cc-status
    // symlink in iTerm2's dot dir; we keep it pointed at the running
    // app's bundle binary. Only re-point it when this launch is a
    // newer version than the previous one, so launching an older
    // build never downgrades the deployed cc-status. We still repair
    // the symlink on any launch when it is missing or resolves to a
    // bundle that was moved, renamed, or deleted. Gated on the
    // (NoSync) cached install flag — the vast majority of users never
    // install the cc-status hook, and they shouldn't pay the cost of
    // touching the dot dir and a symlink on every launch.
    // reconcileHooksCache above just refreshed the flag from disk, so
    // a manual edit of ~/.claude/settings.json is detected next launch.
    if ([iTermClaudeCodeOnboarding hooksAlreadyInstalled]) {
        NSString *previousVersion = [iTermPreferences appVersionBeforeThisLaunch];
        NSString *currentVersion = [[[NSBundle mainBundle] infoDictionary] objectForKey:@"CFBundleVersion"];
        const BOOL launchedNewerVersion =
            (previousVersion == nil) ||
            (currentVersion != nil && [self version:currentVersion newerThan:previousVersion]);
        if (launchedNewerVersion || ![iTermClaudeCodeOnboarding ccStatusSymlinkIsHealthy]) {
            [iTermClaudeCodeOnboarding ensureCCStatusSymlink];
        }
    }
    [iTermClaudeWatcher start];
    [[iTermClaudeIntegrationHealthMonitor instance] start];
    [iTermClaudeCodeModeController start];
    if (_workgroupsMenuItem) {
        [iTermWorkgroupMenu attachTo:_workgroupsMenuItem
                           separator:_workgroupsSeparator];
    }
    [[iTermSessionStatusCountVariables sharedInstance] start];
    [[iTermAIMenuBarStatusController sharedInstance] start];
#if DEBUG
    NSMenu *appMenu = [[[[NSApp mainMenu] itemArray] firstObject] submenu];
    [appMenu addItem:[NSMenuItem separatorItem]];

    // Localization unneeded
    NSMenuItem *item = [[[NSMenuItem alloc] initWithTitle:@"Toggle Key Recording" action:@selector(toggleKeyRecording:) keyEquivalent:@""] autorelease];
    [appMenu addItem:item];

    // Localization unneeded
    item = [[[NSMenuItem alloc] initWithTitle:@"Replay Recorded Keys" action:@selector(replayRecordedKeys:) keyEquivalent:@""] autorelease];
    [appMenu addItem:item];
#endif
}

#if ITERM_DEBUG
- (IBAction)debugCheckSettingsControlTruncation:(id)sender {
    [[PreferencePanel sharedInstance] debugCheckControlTruncation];
}
#endif

#if DEBUG
- (IBAction)toggleKeyRecording:(id)sender {
    [iTermKeyEventRecorder toggle];
}

static iTermKeyEventReplayer *gReplayer;

- (IBAction)replayRecordedKeys:(id)sender {
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    // Localization unneeded
    panel.title = @"Choose a JSON File";
    panel.allowedContentTypes = @[ UTTypeJSON ];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    NSURL *defaultDirectoryURL = [NSURL fileURLWithPath:@"/tmp" isDirectory:YES];
    [panel setDirectoryURL:defaultDirectoryURL];
    panel.nameFieldStringValue = @"recorded-keys.json";

    if ([panel runModal] == NSModalResponseOK) {
        NSURL *selectedFileURL = panel.URL;
        const pid_t pid = [self pidForReplay];
        if (!pid) {
            return;
        }
        [gReplayer stop];
        gReplayer = [[iTermKeyEventReplayer alloc] initWithPath:selectedFileURL.path windowNumber:NSApp.keyWindow.windowNumber pid:pid];
        [gReplayer start];
    }
}

- (pid_t)pidForReplay {
    iTermVariableScope *scope = iTermController.sharedInstance.currentTerminal.currentSession.variablesScope;
    const pid_t pid = [[scope valueForVariableName:iTermVariableKeySessionJobPid] intValue];
    return pid;
}
#endif

- (NSMenu *)statusBarMenu {
    NSMenu *menu = [[[NSMenu alloc] init] autorelease];
    NSMenuItem *item;

    item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusMenu.Settings", nil, [NSBundle mainBundle], @"Settings", @"Status-icon menu item to open Settings")
                                       action:@selector(showAndOrderFrontRegardlessPrefWindow:)
                                keyEquivalent:@""] autorelease];
    [menu addItem:item];

    item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusMenu.BringAllToFront", nil, [NSBundle mainBundle], @"Bring All Windows to Front", @"Status-icon menu item to bring all windows to front")
                                       action:@selector(arrangeInFront:)
                                keyEquivalent:@""] autorelease];
    [menu addItem:item];

    item = [[[NSMenuItem alloc] init] autorelease];
    _statusIconBuriedSessions = [[[NSMenu alloc] init] autorelease];
    item.submenu = _statusIconBuriedSessions;
    item.title = NSLocalizedStringWithDefaultValue(@"StatusMenu.BuriedSessions", nil, [NSBundle mainBundle], @"Buried Sessions", @"Status-icon submenu title for buried sessions");
    [menu addItem:item];

    [[iTermBuriedSessions sharedInstance] setMenus:[NSArray arrayWithObjects:_buriedSessions, _statusIconBuriedSessions, nil]];

    item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusMenu.CheckForUpdates", nil, [NSBundle mainBundle], @"Check For Updates", @"Status-icon menu item to check for updates")
                                       action:@selector(checkForUpdatesFromMenu:)
                                keyEquivalent:@""] autorelease];
    [menu addItem:item];

    NSMenuItem *mainMenuItem = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusMenu.MainMenu", nil, [NSBundle mainBundle], @"Main Menu", @"Status-icon submenu title mirroring the main menu") action:nil keyEquivalent:@""] autorelease];
    mainMenuItem.identifier = @"iTermStatusMenuMainMenu";
    mainMenuItem.submenu = [[NSApp mainMenu] it_deepCopy];
    [menu addItem:mainMenuItem];
    
    item = [[[NSMenuItem alloc] initWithTitle:NSLocalizedStringWithDefaultValue(@"StatusMenu.QuitiTerm2", nil, [NSBundle mainBundle], @"Quit iTerm2", @"Status-icon menu item to quit iTerm2")
                                       action:@selector(terminate:)
                                keyEquivalent:@""] autorelease];
    [menu addItem:item];
    return menu;
}

#pragma mark - Notifications

- (void)workspaceSessionDidBecomeActive:(NSNotification *)notification {
    _workspaceSessionActive = YES;
}

- (void)workspaceSessionDidResignActive:(NSNotification *)notification {
    _workspaceSessionActive = NO;
}

// Sparkle posts SUUpdaterWillRestartNotification, and separately calls the updater
// delegate (softwareUpdaterWillInstallUpdateAndRelaunch below), before it asks us
// to quit for an update. Either one is enough; both run so that a change in one
// path cannot silently stop state from being saved.
- (void)sparkleWillRestartApp:(NSNotification *)notification {
    SLog(@"Sparkle is about to restart the app");
    [NSApp invalidateRestorableState];
    [[NSApp windows] makeObjectsPerformSelector:@selector(invalidateRestorableState)];
    _sparkleRestarting = YES;
    iTermRestorableStateController.forceSaveState = YES;
}

- (void)softwareUpdaterWillInstallUpdateAndRelaunch {
    [self sparkleWillRestartApp:nil];
}

// Sparkle 2 quits the app by having its Updater.app agent send a quit Apple
// event. If we are handling such an event right now, the quit is an update.
// This is the last line of defense for saving state when neither the
// notification nor the delegate callback arrived.
- (BOOL)quitWasRequestedBySparkle {
    NSAppleEventDescriptor *event = [[NSAppleEventManager sharedAppleEventManager] currentAppleEvent];
    if (!event || event.eventClass != kCoreEventClass || event.eventID != kAEQuitApplication) {
        SLog(@"Quit was not requested by a Quit Apple event");
        return NO;
    }
    // keyAddressAttr is the target (us), not the sender. The sender's pid is
    // keySenderPIDAttr, which the Apple Event Manager fills in as typeSInt32.
    // Fall back to keyOriginalAddressAttr for an event that was forwarded.
    pid_t pid = 0;
    NSAppleEventDescriptor *senderPID = [event attributeDescriptorForKeyword:keySenderPIDAttr];
    if (senderPID.data.length == sizeof(SInt32)) {
        SInt32 value = 0;
        [senderPID.data getBytes:&value length:sizeof(value)];
        pid = value;
    } else {
        NSAppleEventDescriptor *original = [event attributeDescriptorForKeyword:keyOriginalAddressAttr];
        NSAppleEventDescriptor *pidDescriptor = [original coerceToDescriptorType:typeKernelProcessID];
        if (pidDescriptor.data.length != sizeof(pid_t)) {
            SLog(@"Quit event has no sender pid: spid=%@ from=%@", senderPID, original);
            return NO;
        }
        [pidDescriptor.data getBytes:&pid length:sizeof(pid)];
    }
    if (pid <= 0) {
        SLog(@"Quit event has an invalid sender pid %d", pid);
        return NO;
    }
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    SLog(@"Quit event came from pid %d, %@", pid, app.bundleIdentifier);
    return [app.bundleIdentifier hasPrefix:@"org.sparkle-project.Sparkle"];
}

- (void)itermDidDecodeWindowRestorableState:(NSNotification *)notification {
    DLog(@"orphansAdopted=%@", @(_orphansAdopted));
    // Reconstruct any ready workgroups BEFORE orphan adoption. Workgroup
    // peers run in servers too; reconstruct reattaches them, which moves
    // their server children out of the adopter's unattachedChildren set.
    // If adoption ran first it would pull the live diff/code-review peers
    // into stray standalone windows instead of back into the workgroup.
    // Doing it explicitly here (rather than relying on the coordinator's
    // own notification observer firing first) makes the ordering
    // deterministic.
    [[WorkgroupRestorationCoordinator sharedInstance] reconstructReadyAnchors];
    if (!_orphansAdopted && [[iTermController sharedInstance] numberOfDecodesPending] == 0) {
        _orphansAdopted = YES;
        [[iTermOrphanServerAdopter sharedInstance] openWindowWithOrphansWithCompletion:nil];
        _postRestorationStepsFinished = YES;
        [self maybeReportSessionRestorationComplete];
        [[iTermFramerPaneStrandedFinder sharedInstance] restorationDidSettle];
    }
}

// AI chat reconciles its persisted session watchers once this reports, so it
// must not report while a restored session might still be missing. That needs
// all of: every restored window's completion handler has run (this includes
// native full screen windows, whose restoration is deferred past the
// post-restoration block); the post-restoration steps (buried sessions,
// workgroup reconstruction, orphan adoption kickoff) have run; and no window
// is still decoding its restorable state.
- (void)maybeReportSessionRestorationComplete {
    if (_sessionRestorationReported || !_windowRestorationFinished || !_postRestorationStepsFinished) {
        return;
    }
    if ([[iTermController sharedInstance] numberOfDecodesPending] > 0) {
        if (!_sessionRestorationDecodeObserver) {
            __weak __typeof(self) weakSelf = self;
            _sessionRestorationDecodeObserver =
                [[[NSNotificationCenter defaultCenter] addObserverForName:iTermDidDecodeWindowRestorableStateNotification
                                                                   object:nil
                                                                    queue:nil
                                                               usingBlock:^(NSNotification *notification) {
                    [weakSelf maybeReportSessionRestorationComplete];
                }] retain];
        }
        return;
    }
    if (_sessionRestorationDecodeObserver) {
        [[NSNotificationCenter defaultCenter] removeObserver:_sessionRestorationDecodeObserver];
        [_sessionRestorationDecodeObserver release];
        _sessionRestorationDecodeObserver = nil;
    }
    // Rebuild any workgroups whose windows are now in place before declaring
    // their peer sessions present. This is idempotent.
    [[WorkgroupRestorationCoordinator sharedInstance] reconstructReadyAnchors];
    [self reportSessionRestorationComplete];
}

// Restored and adopted sessions now exist, so AI chat can tell a watched
// session that is gone for good from one that just hasn't been restored yet.
// Orphan adoption is still finishing asynchronously at this point, but an
// adopted orphan gets a fresh stableID and so can never be a watcher's target.
- (void)reportSessionRestorationComplete {
    if (_sessionRestorationReported) {
        return;
    }
    _sessionRestorationReported = YES;
    [iTermSpacesRestorationNotice windowsDidFinishRestoring:[self restorableStateWindows]];
    [iTermChatTimerLaunch sessionsDidFinishRestoring];
    [[iTermAgentConversationResumeOffers shared] sessionsDidFinishRestoring];
    [iTermLaunchExperienceController sessionsDidFinishRestoring];
}

- (void)dynamicToolsDidChange:(NSNotification *)notification {
    [iTermToolbeltView populateMenu:toolbeltMenu];
}

- (void)processTypeDidChange:(NSNotification *)notification {
    DLog(@"Process type did change obj=%@ userinfo=%@\n%@", notification.object, notification.userInfo, [NSThread callStackSymbols]);
    [self updateProcessType];
}

- (void)windowArrangementsDidChange:(id)sender {
    [self updateRestoreWindowArrangementsMenu:windowArrangements_ asTabs:NO fromDock:NO];
    [self updateRestoreWindowArrangementsMenu:windowArrangementsAsTabs_ asTabs:YES fromDock:NO];
}

- (void)toolDidToggle:(NSNotification *)notification {
    NSString *theName = [notification object];
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        [[term toolbelt] toggleToolWithName:theName];
        [term refreshTools];
    }
    // Look up by identifier ("Toolbelt.<name>", set in +addToolsToMenu:), not title,
    // since titles are localized but identifiers are not.
    NSMenuItem *menuItem = [toolbeltMenu it_itemWithIdentifier:[@"Toolbelt." stringByAppendingString:theName]];

    NSInteger newState = ([menuItem state] == NSControlStateValueOn) ? NSControlStateValueOff : NSControlStateValueOn;
    [menuItem setState:newState];
}

- (void)revealWithURL:(NSURL *)url {
    NSURLComponents *components = [[[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO] autorelease];
    NSURLQueryItem *item = [components.queryItems it_objectPassingTest:^BOOL(NSURLQueryItem *item, NSUInteger index, BOOL *stop) {
        return [item.name isEqualToString:@"sessionid"];
    }];
    if (item) {
        [iTermController.sharedInstance revealSessionID:item.value];
        return;
    }
}

- (BOOL)handleInternalURL:(NSURL *)url {
    return [self handleiTerm2URL:url internal:YES];
}

// Internal means we don't go through AppKit's URL handling; it's a direct call within the app.
- (BOOL)handleiTerm2URL:(NSURL *)url internal:(BOOL)internal {
    NSURLComponents *components = [[[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO] autorelease];
    if ([components.path isEqualToString:@"reveal"]) {
        [self revealWithURL:url];
        return YES;
    }
    if ([components.path isEqualToString:@"explain"]) {
        [[iTermCommandExplainer instance] explainWithURL:url];
        return YES;
    }
    if ([components.path isEqualToString:@"disable-secure-keyboard-entry-indicator"] && internal) {
        [iTermAdvancedSettingsModel setShowSecureKeyboardEntryIndicator:NO];
    }
    if ([components.path isEqualToString:@"copy-block"]) {
        NSString *guid = [components.queryItems it_objectPassingTest:^BOOL(NSURLQueryItem *element, NSUInteger index, BOOL *stop) {
            return [element.name isEqualToString:@"guid"];
        }].value;
        if (!guid) {
            guid = [[[iTermController sharedInstance] currentTerminal] currentSession].guid;
        }
        NSString *blockID = [components.queryItems it_objectPassingTest:^BOOL(NSURLQueryItem *element, NSUInteger index, BOOL *stop) {
            return [element.name isEqualToString:@"block"];
        }].value;
        if (guid && blockID) {
            PTYSession *session = [[iTermController sharedInstance] sessionWithGUID:guid];
            if (!session) {
                RLog(@"No session with guid %@", guid);
                return YES;
            }
            [session copyTextFromBlockWithID:blockID];
        }
        return YES;
    }
    if ([components.path isEqualToString:@"/command"]) {
        [self runCommandFromURL:components internal:internal];
        return YES;
    }
    if (internal) {
        if ([components.path isEqualToString:@"disable-command-selection"]) {
            [self disableCommandSelection];
            return YES;
        }
    }
    if ([components.path isEqualToString:@"triggers"]) {
        [TriggerController importTriggersFromURL:url];
        return YES;
    }
    if ([components.path isEqualToString:@"/compound-location"]) {
        [self revealLocationFromURL:url];
    }
    if ([components.path isEqualToString:@"annotation"]) {
        [self revealAnnotationFromURL:url];
    }
    if ([components.path isEqualToString:@"unlink-session-chat"]) {
        [self unlinkSessionChatFromURL:url];
    }
    if ([components.path isEqualToString:@"reveal-chat-for-session"]) {
        [self revealChatForSessionFromURL:url];
    }
    if ([components.path isEqualToString:@"reveal-mark"]) {
        [self revealMarkFromURL:url];
    }
    if ([components.path isEqualToString:@"disable-streaming-session-chat"]) {
        [self stopStreamingSessionChatFromURL:url];
    }
    if ([components.path isEqualToString:@"pop-channel"]) {
        [self popChannel:url];
    }
    if ([components.path isEqualToString:@"unpin-hotkey-window"]) {
        [self unpinHotkeyWindowFromURL:url];
    }
    return NO;
}

- (void)disableCommandSelection {
    [iTermPreferences setBool:NO forKey:kPreferenceKeyClickToSelectCommand];
    [iTermSettingsRouter revealSettingWithKey:kPreferenceKeyClickToSelectCommand];
}

- (void)revealChatForSessionFromURL:(NSURL *)url {
    NSURLComponents *components = [[[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO] autorelease];
    NSString *guid = nil;
    NSString *token = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"s"] && !guid) {
            guid = item.value;
        } else if ([item.name isEqualToString:@"t"]) {
            token = item.value;
        }
    }
    if (!guid) {
        return;
    }
    if (![[NSWorkspace sharedWorkspace] it_checkToken:token]) {
        return;
    }
    NSString *chatID = [iTermChatDatabase firstChatIDForSessionGuid:guid];
    if (!chatID) {
        return;
    }
    [[iTermChatWindowController instanceShowingErrors:YES] showChatWindow];
    [[iTermChatWindowController instanceShowingErrors:NO] selectChatWithID:chatID];

}

- (void)unpinHotkeyWindowFromURL:(NSURL *)url {
    NSURLComponents *components = [[[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO] autorelease];
    NSString *guid = nil;
    NSString *token = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"s"] && !guid) {
            guid = item.value;
        } else if ([item.name isEqualToString:@"t"]) {
            token = item.value;
        }
    }
    if (!guid) {
        return;
    }
    if (![[NSWorkspace sharedWorkspace] it_checkToken:token]) {
        DLog(@"Bad token for unpin-hotkey-window");
        return;
    }
    PTYSession *session = [[iTermController sharedInstance] sessionWithGUID:guid];
    if (!session) {
        DLog(@"No session with guid %@", guid);
        return;
    }
    PseudoTerminal *term = [PseudoTerminal castFrom:session.delegate.realParentWindow];
    iTermProfileHotKey *profileHotkey = [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:term];
    if (!profileHotkey) {
        DLog(@"Session %@ is not in a hotkey window", guid);
        return;
    }
    DLog(@"Unpin hotkey window for session %@", guid);
    profileHotkey.autoHides = YES;
}

- (void)popChannel:(NSURL *)url {
    NSURLComponents *components = [[[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO] autorelease];
    NSString *guid = nil;
    NSString *token = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"s"] && !guid) {
            guid = item.value;
        } else if ([item.name isEqualToString:@"t"]) {
            token = item.value;
        }
    }
    if (!guid) {
        return;
    }
    if (![[NSWorkspace sharedWorkspace] it_checkToken:token]) {
        return;
    }
    PTYSession *session = [[iTermController sharedInstance] sessionWithGUID:guid];
    if (!session) {
        return;
    }
    NSString *parentGuid = session.channelParentGuid;
    if (!parentGuid) {
        return;
    }
    PTYSession *parent = [[[iTermBuriedSessions sharedInstance] buriedSessions] it_objectPassingTest:^BOOL(PTYSession *element, NSUInteger index, BOOL *stop) {
        return [element.guid isEqualToString:parentGuid];
    }];
    if (!parent) {
        return;
    }
    [session.delegate swapSession:session withBuriedSession:parent];
}

- (void)stopStreamingSessionChatFromURL:(NSURL *)url {
    NSURLComponents *components = [[[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO] autorelease];
    NSString *guid = nil;
    NSString *token = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"s"] && !guid) {
            guid = item.value;
        } else if ([item.name isEqualToString:@"t"]) {
            token = item.value;
        }
    }
    if (!guid) {
        return;
    }
    if (![[NSWorkspace sharedWorkspace] it_checkToken:token]) {
        return;
    }
    [[iTermChatWindowController instanceIfExists] stopStreamingSession:guid];
}

- (void)unlinkSessionChatFromURL:(NSURL *)url {
    NSURLComponents *components = [[[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO] autorelease];
    NSString *guid = nil;
    NSString *token = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"s"] && !guid) {
            guid = item.value;
        } else if ([item.name isEqualToString:@"t"]) {
            token = item.value;
        }
    }
    if (!guid) {
        return;
    }
    if (![[NSWorkspace sharedWorkspace] it_checkToken:token]) {
        return;
    }
    [iTermChatDatabase unlinkSessionGuid:guid];
}

- (void)revealMarkFromURL:(NSURL *)url {
    NSURLComponents *components = [[[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO] autorelease];
    NSString *guid = nil;
    NSString *markID = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"s"] && !guid) {
            guid = item.value;
        } else if ([item.name isEqualToString:@"m"] && !markID) {
            markID = item.value;
        }
    }
    if (!guid) {
        return;
    }
    PTYSession *session = [[iTermController sharedInstance] anySessionWithGUID:guid];
    if (!session || !markID) {
        return;
    }
    [session revealPromptMarkWithID:markID];
    [session reveal];
}

- (void)revealAnnotationFromURL:(NSURL *)url {
    NSURLComponents *components = [[[NSURLComponents alloc] initWithURL:url resolvingAgainstBaseURL:NO] autorelease];
    NSString *guid = nil;
    NSString *ann = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"s"] && !guid) {
            guid = item.value;
        } else if ([item.name isEqualToString:@"ann"] && !ann) {
            ann = item.value;
        }
    }
    if (!guid) {
        return;
    }
    PTYSession *session = [[iTermController sharedInstance] anySessionWithGUID:guid];
    if (!session) {
        return;
    }
    [session revealAnnotation:ann];
    [session reveal];
}

- (void)revealLocationFromURL:(NSURL *)url {
    NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    iTermSelection *selection = [[[iTermSelection alloc] init] autorelease];
    NSString *guid = nil;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"session"]) {
            guid = item.value;
            break;
        }
    }
    if (!guid) {
        return;
    }
    PTYSession *session = [[iTermController sharedInstance] anySessionWithGUID:guid];
    selection.delegate = session.textview;
    for (NSURLQueryItem *item in components.queryItems) {
        if ([item.name isEqualToString:@"sub"]) {
            iTermSubSelection *sub = [[[iTermSubSelection alloc] initWithCompactString:item.value
                                                                                screen:session.screen] autorelease];
            if (sub) {
                [selection addSubSelection:sub];
            }
        }
    }
    if (selection.allSubSelections.count == 0) {
        return;
    }
    [session reveal];
    [session revealSelection:selection];
}

- (void)runCommandFromURL:(NSURLComponents *)components internal:(BOOL)internal {
    NSString *hostname = [components.host sanitizedHostname];
    NSString *username = [components.user sanitizedUsername];
    NSString *command = [[[components.queryItems it_objectPassingTest:^BOOL(NSURLQueryItem *element, NSUInteger index, BOOL *stop) {
        return [element.name isEqualToString:@"c"];
    }].value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] removingInvisibles];
    NSString *directory = [components.queryItems it_objectPassingTest:^BOOL(NSURLQueryItem *element, NSUInteger index, BOOL *stop) {
        return [element.name isEqualToString:@"d"];
    }].value;
    const BOOL silent = ([components.queryItems it_objectPassingTest:^BOOL(NSURLQueryItem *element, NSUInteger index, BOOL *stop) {
        return [element.name isEqualToString:@"silent"];
    }] != nil);
    iTermCommandURLHandler *handler = [[[iTermCommandURLHandler alloc] initWithCommand:command
                                                                              hostname:hostname
                                                                              username:username
                                                                             directory:directory
                                                                              offerTab:(iTermController.sharedInstance.currentTerminal != nil)
                                                                                silent:silent] autorelease];
    [handler showWithCompletion:^(iTermCommandURLHandler *handler) {
        if ([handler.action isEqualTo: iTermCommandURLHandler.openInWindow]) {
            [[iTermController sharedInstance] openWindow:YES
                                                 command:nil
                                             initialText:handler.command
                                               directory:handler.directory
                                                hostname:handler.hostname
                                                username:handler.username];
        } else if ([handler.action isEqualTo: iTermCommandURLHandler.openInTab]) {
            [[iTermController sharedInstance] openWindow:NO
                                                 command:nil
                                             initialText:handler.command
                                               directory:handler.directory
                                                hostname:handler.hostname
                                                username:handler.username];
        } else if ([handler.action isEqualTo: iTermCommandURLHandler.runInCurrentTab]) {
            [[[[iTermController sharedInstance] currentTerminal] currentSession] runCommand:handler.command
                                                                                inDirectory:handler.directory
                                                                                     onHost:handler.hostname
                                                                                     asUser:handler.username];
        } else if ([handler.action isEqual:iTermCommandURLHandler.runSilently] && internal) {
            NSArray<NSString *> *parts = [handler.command componentsInShellCommand];
            if (parts.count > 0) {
                [iTermBufferedCommandRunner runCommandWithPath:@"/bin/sh"
                                                     arguments:@[ @"-c", handler.command ?: @"" ]
                                                        window:[[[iTermController sharedInstance] currentTerminal] window]];
            }
        }
    }];
}

- (void)getUrl:(NSAppleEventDescriptor *)event withReplyEvent:(NSAppleEventDescriptor *)replyEvent {
    NSString *urlStr = [[event paramDescriptorForKeyword:keyDirectObject] stringValue];
    NSURL *url = [NSURL URLWithString:urlStr];
    NSString *scheme = [url scheme];

    if ([scheme isEqualToString:@"iterm2"]) {
        [self handleiTerm2URL:url internal:NO];
        return;
    }

    // If the OS (or `open -a iTerm <url>`, Velja, vim gx, etc.) hands us a web URL
    // and the user hasn't bound this scheme to a specific profile, open it in the
    // built-in web browser rather than launching a terminal. See issue 12431.
    if ([iTermBrowserGateway schemeRoutesToBuiltInBrowser:scheme] &&
        ![[iTermLaunchServices sharedInstance] profileForScheme:scheme]) {
        if ([[iTermController sharedInstance] openURL:url
                                              target:nil
                                           openStyle:iTermOpenStyleTab
                                              select:YES]) {
            return;
        }
        // The built-in browser isn't available (browser profiles disabled or the
        // plugin isn't installed). If it's the missing-plugin case, offer the
        // plugin once (permanently silenceable), then fall through to the legacy
        // behavior below.
        if ([iTermBrowserGateway shouldOfferPlugin]) {
            switch ([iTermBrowserGateway upsell]) {
                case iTermTriStateTrue:
                    // User is downloading the plugin; nothing to open right now.
                    return;
                case iTermTriStateOther:
                    // User cancelled.
                    return;
                case iTermTriStateFalse:
                    // “Use System Browser”: fall through to the legacy behavior
                    // below. We deliberately avoid handing the URL back to the OS
                    // default browser here because that would loop if iTerm2 is
                    // itself the default browser.
                    break;
            }
        }
    }

    Profile *profile = [[iTermLaunchServices sharedInstance] profileForScheme:scheme];
    if (!profile) {
        profile = [[ProfileModel sharedInstance] defaultBookmark];
    }
    if (profile) {
        iTermProfileHotKey *profileHotkey = [[iTermHotKeyController sharedInstance] profileHotKeyForGUID:profile[KEY_GUID]];
        PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
        BOOL launch = NO;
        if (profileHotkey) {
            const BOOL newWindowCreated = [[iTermHotKeyController sharedInstance] showWindowForProfileHotKey:profileHotkey
                                                                                                         url:url];
            if (!newWindowCreated) {
                launch = YES;
                term = profileHotkey.windowController;
            }
        } else {
            launch = YES;
        }
        if (launch) {
            [iTermSessionLauncher launchBookmark:profile
                                      inTerminal:term
                                           style:iTermOpenStyleTab
                                         withURL:urlStr
                                hotkeyWindowType:iTermHotkeyWindowTypeNone
                                         makeKey:NO
                                     canActivate:NO
                              respectTabbingMode:YES
                                           index:nil
                                         command:nil
                                     makeSession:nil
                                  didMakeSession:nil
                                      completion:nil];
        }
    }
}

- (void)reloadMenus:(NSNotification *)aNotification {
    PseudoTerminal *frontTerminal = [self currentTerminal];
    if (frontTerminal != [aNotification object]) {
        return;
    }

    [self buildSessionSubmenu: aNotification];
}

- (void)updateAddressBookMenu:(NSNotification *)aNotification {
    DLog(@"Updating Profile menu");
    iTermProfileModelJournalParams *params = [[[iTermProfileModelJournalParams alloc] init] autorelease];
    const BOOL openInWindow = [iTermAdvancedSettingsModel openProfilesInNewWindow];
    if (openInWindow) {
        params.selector = @selector(newSessionInWindowAtIndex:);
        params.alternateSelector = @selector(newSessionInTabAtIndex:);
    } else {
        params.selector = @selector(newSessionInTabAtIndex:);
        params.alternateSelector = @selector(newSessionInWindowAtIndex:);
    }
    // Profiles-menu items 2 and 3 are a normal/Option-alternate pair whose wording flips with
    // openProfilesInNewWindow: when new profiles open in a window by default, Option opens a tab
    // (and vice versa). Assign the full localized title for the current mode rather than string-
    // replacing "Window"<->"Tab" on the live title, which silently no-ops once the titles are
    // localized. The items keep their identifiers, so MainMenuMangler's icon lookup is unaffected.
    [bookmarkMenu itemAtIndex:2].title = openInWindow
        ? NSLocalizedStringWithDefaultValue(@"ProfilesMenu.PressOptionForNewTab", nil, [NSBundle mainBundle], @"Press Option for New Tab", @"Profiles menu item shown when new profiles open in a window by default; holding Option opens a new tab instead.")
        : NSLocalizedStringWithDefaultValue(@"ProfilesMenu.PressOptionForNewWindow", nil, [NSBundle mainBundle], @"Press Option for New Window", @"Profiles menu item shown when new profiles open in a tab by default; holding Option opens a new window instead.");
    [bookmarkMenu itemAtIndex:3].title = openInWindow
        ? NSLocalizedStringWithDefaultValue(@"ProfilesMenu.OpenInNewTab", nil, [NSBundle mainBundle], @"Open In New Tab", @"Profiles menu item (shown while Option is held) that opens the selected profile in a new tab.")
        : NSLocalizedStringWithDefaultValue(@"ProfilesMenu.OpenInNewWindow", nil, [NSBundle mainBundle], @"Open In New Window", @"Profiles menu item (shown while Option is held) that opens the selected profile in a new window.");
    params.openAllSelector = @selector(newSessionsInWindow:);
    params.alternateOpenAllSelector = @selector(newSessionsInWindow:);
    params.target = [iTermController sharedInstance];

    NSDictionary<NSString *, NSNumber *> *shortcutsChanged =
    [iTermProfilesMenuController applyJournal:[aNotification userInfo]
                                       toMenu:bookmarkMenu
                               startingAtItem:5
                                       params:params];
    // See issue 6254.
    NSNumber *fShortcut = shortcutsChanged[@"F"];
    if (fShortcut) {
        if (fShortcut.boolValue) {
            // Added a menu item with cmd-ctrl-F as the shortcut. Change enter full screen to cmd-enter.
            [_enterFullScreenMenuItem setKeyEquivalent:@"\n"];
            [_enterFullScreenMenuItem setKeyEquivalentModifierMask:NSEventModifierFlagCommand];
        } else {
            // Removed a menu item with cmd-ctrl-F as the shortcut. Change enter full screen to cmd-F.
            [_enterFullScreenMenuItem setKeyEquivalent:@"f"];
            [_enterFullScreenMenuItem setKeyEquivalentModifierMask:(NSEventModifierFlagCommand |
                                                                    NSEventModifierFlagControl)];
        }
    }
}

#pragma mark - Startup Helpers

- (void)complainIfNightlyBuildIsTooOld {
    if (![NSBundle it_isNightlyBuild]) {
        return;
    }
    // A unit test host runs unattended; the modal warning would sit unanswered
    // and stall the run until the runner gives up.
    if ([NSApp isRunningUnitTests]) {
        DLog(@"Skip old-nightly warning in unit tests");
        return;
    }
    NSTimeInterval age = -[[NSBundle it_buildDate] timeIntervalSinceNow];
    if (age > 30 * 24 * 60 * 60) {
        iTermWarningSelection selection =
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"NightlyBuild.OldWarning", nil, [NSBundle mainBundle], @"This nightly build is over 30 days old. Consider updating soon: you may be suffering from awful bugs in blissful ignorance.", @"Warning that the nightly build is over 30 days old")
                                   actions:@[ NSLocalizedStringWithDefaultValue(@"NightlyBuild.TakeMyChances", nil, [NSBundle mainBundle], @"I’ll Take My Chances", @"Button to dismiss the old-nightly-build warning without updating"), [iTermWarningAction localOnlyActionWithLabel:NSLocalizedStringWithDefaultValue(@"NightlyBuild.UpdateNow", nil, [NSBundle mainBundle], @"Update Now", @"Button to update now")] ]
                                identifier:@"NoSyncVeryOldNightlyBuildWarning"
                               silenceable:kiTermWarningTypeSilenceableForOneMonth
                                    window:nil];
        if (selection == kiTermWarningSelection1) {
            [[iTermSoftwareUpdater shared] checkForUpdates:nil];
        }
    }
}

// This performs startup activities as long as they haven't been run before.
- (void)performStartupActivities {
    DLog(@"performStartupActivities");
    if (gStartupActivitiesPerformed) {
        DLog(@"Already done");
        return;
    }
    gStartupActivitiesPerformed = YES;
    if (quiet_) {
        NSString *compareInput = [self parseCompareRenderingFromArguments];
        if (compareInput) {
            NSInteger rows = [self parseIntegerArgument:@"-rows" defaultValue:24];
            NSInteger cols = [self parseIntegerArgument:@"-columns" defaultValue:80];
            [iTermRenderingComparer compareAndExit:compareInput rows:rows columns:cols];
            // compareAndExit calls exit() and does not return.
        }
        DLog(@"Launched in quiet mode. Return early.");
        // iTerm2 was launched with "open file" that turns off startup activities.
        [_untitledWindowStateMachine didFinishInitialization];
        [[iTermSoftwareUpdater shared] start];
        [[iTermBackupUpdateChecker shared] start];
        return;
    }
    [[iTermController sharedInstance] setStartingUp:YES];

    // Check if we have an autolaunch script to execute. Do it only once, i.e. at application launch.
    BOOL ranAutoLaunchScripts = NO;
    if (![self isAppleScriptTestApp] &&
        ![[NSApplication sharedApplication] isRunningUnitTests]) {
        DLog(@"Run autolaunch scripts if needed");
        ranAutoLaunchScripts = [self.scriptsMenuController runAutoLaunchScriptsIfNeeded];
    }
    DLog(@"ranAutoLaunchScripts=%@", @(ranAutoLaunchScripts));

    if ([WindowArrangements defaultArrangementName] == nil &&
        [WindowArrangements arrangementWithName:LEGACY_DEFAULT_ARRANGEMENT_NAME] != nil) {
        [WindowArrangements makeDefaultArrangement:LEGACY_DEFAULT_ARRANGEMENT_NAME];
    }

    if ([iTermPreferences boolForKey:kPreferenceKeyOpenBookmark]) {
        // Open bookmarks window at startup.
        [[iTermProfilesWindowController sharedInstance] showWindow:nil];
    }

    DLog(@"terminals=%@", [[iTermController sharedInstance] terminals]);
    DLog(@"profileHotKeys=%@", [[iTermHotKeyController sharedInstance] profileHotKeys]);
    DLog(@"buriedSessions=%@", [[iTermBuriedSessions sharedInstance] buriedSessions]);

    if ([iTermPreferences boolForKey:kPreferenceKeyOpenArrangementAtStartup]) {
        // Open the saved arrangement at startup.
        [[iTermController sharedInstance] loadWindowArrangementWithName:[WindowArrangements defaultArrangementName]];
    } else if ([self shouldOpenUntitledFileAfterRunningAutoLaunchScripts:ranAutoLaunchScripts]) {
        // This opens the initial untitled window when needed. -applicationOpenUntitledFile is
        // called for both the initial window (unreliably) and also when clicking on the dock with
        // no windows.
        [_untitledWindowStateMachine maybeOpenUntitledFile];
    }
    [_untitledWindowStateMachine didFinishInitialization];

    [[iTermController sharedInstance] setStartingUp:NO];
    [PTYSession removeAllRegisteredSessions];

    [iTermLaunchExperienceController performStartupActivities];

    // Begin scheduled update checks only now that the initial window exists. On
    // the second launch Sparkle shows its permission prompt, which is an ordinary
    // window; started any earlier, the first terminal window would open on top
    // of it and take focus.
    [[iTermSoftwareUpdater shared] start];
    // Independent of Sparkle: a second appcast that is published only when Sparkle
    // itself is known to be broken in a shipped version.
    [[iTermBackupUpdateChecker shared] start];
}

- (BOOL)shouldOpenUntitledFileAfterRunningAutoLaunchScripts:(BOOL)ranAutoLaunchScripts {
    if ([self isAppleScriptTestApp]) {
        return NO;
    }
    if ([[NSApplication sharedApplication] isRunningUnitTests]) {
        return NO;
    }
    if (![iTermAdvancedSettingsModel openNewWindowAtStartup]) {
        return NO;
    }

    if ([iTermPreferences boolForKey:kPreferenceKeyOpenArrangementAtStartup]) {
        return NO;
    }
    if ([iTermPreferences boolForKey:kPreferenceKeyOpenNoWindowsAtStartup]) {
        return NO;
    }
    if ([[[iTermController sharedInstance] terminals] count] > 0) {
        return NO;
    }
    const BOOL alwaysOpen = [iTermPreferences boolForKey:kPreferenceKeyAlwaysOpenWindowAtStartup];
    if (alwaysOpen) {
        return YES;
    }
    if (ranAutoLaunchScripts) {
        return NO;
    }
    if ([[[iTermHotKeyController sharedInstance] profileHotKeys] count] > 0) {
        return NO;
    }
    if ([[[iTermBuriedSessions sharedInstance] buriedSessions] count] > 0) {
        return NO;
    }
    return YES;
}

- (void)createVersionFile {
    NSDictionary *myDict = [[NSBundle bundleForClass:[self class]] infoDictionary];
    NSString *versionString = [myDict objectForKey:@"CFBundleVersion"];
    [versionString writeToFile:[[NSFileManager defaultManager] versionNumberFilename]
                    atomically:NO
                      encoding:NSUTF8StringEncoding
                         error:nil];
}

- (BOOL)quietFileExists {
    return [[NSFileManager defaultManager] fileExistsAtPath:[[NSFileManager defaultManager] quietFilePath]];
}

- (void)checkForQuietMode {
    if ([self parseCommandFromArguments] || [self parseCompareRenderingFromArguments]) {
        quiet_ = YES;
    }
    if ([self quietFileExists]) {
        NSError *error = nil;
        [[NSFileManager defaultManager] removeItemAtPath:[[NSFileManager defaultManager] quietFilePath]
                                                   error:&error];
        if (error) {
            NSLog(@"Failed to remove %@: %@; not launching in quiet mode", [[NSFileManager defaultManager] quietFilePath], error);
        } else {
            NSLog(@"%@ exists, launching in quiet mode", [[NSFileManager defaultManager] quietFilePath]);
            quiet_ = YES;
        }
    }
}

- (BOOL)version:(NSString *)version newerThan:(NSString *)otherVersion {
    id<SUVersionComparison> comparator = [SUStandardVersionComparator defaultComparator];
    NSInteger result = [comparator compareVersion:version toVersion:otherVersion];
    return result == NSOrderedDescending;
}

- (IBAction)copyPerformanceStats:(id)sender {
    NSString *copyString = iTermPreciseTimerGetSavedLogs();
    NSPasteboard *pboard = [NSPasteboard generalPasteboard];
    [pboard declareTypes:[NSArray arrayWithObject:NSPasteboardTypeString] owner:self];
    [pboard setString:copyString forType:NSPasteboardTypeString];
}

- (IBAction)checkForUpdatesFromMenu:(id)sender {
    [[iTermSoftwareUpdater shared] checkForUpdates:sender];
}

// Depth-first search for the menu item wired to a given action, so a
// xib-defined item can be configured in code without an outlet.
- (NSMenuItem *)menuItemWithAction:(SEL)action inMenu:(NSMenu *)menu {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.action == action) {
            return item;
        }
        if (item.submenu) {
            NSMenuItem *found = [self menuItemWithAction:action inMenu:item.submenu];
            if (found) {
                return found;
            }
        }
    }
    return nil;
}

// Give the Companion Device Settings menu item its glyph and hide it entirely
// when companion pairing is disabled (the admin/feature-flag gate).
- (void)updateCompanionMenuItem {
    NSMenuItem *companionItem = [self menuItemWithAction:@selector(pairCompanionDevice:)
                                                 inMenu:[NSApp mainMenu]];
    companionItem.image = [NSImage imageWithSystemSymbolName:SFSymbolGetString(SFSymbolLaptopcomputerAndIphone)
                                  accessibilityDescription:NSLocalizedStringWithDefaultValue(@"Companion.DeviceSettingsAXDescription", nil, [NSBundle mainBundle], @"Companion Device Settings", @"Accessibility description for the companion device settings menu item glyph")];
    companionItem.hidden = ![iTermAdvancedSettingsModel companionPairingAllowed];
}

- (IBAction)pairCompanionDevice:(id)sender {
    [iTermCompanionOnboardingRouter openSettingsOrWizard];
}

- (IBAction)installClaudeCodeIntegration:(id)sender {
    [[iTermClaudeCodeIntegrationMenuController shared] install:sender];
}

- (IBAction)reinstallClaudeCodeIntegration:(id)sender {
    [[iTermClaudeCodeIntegrationMenuController shared] reinstall:sender];
}

- (IBAction)uninstallClaudeCodeIntegration:(id)sender {
    [[iTermClaudeCodeIntegrationMenuController shared] uninstall:sender];
}

#pragma mark - Main Menu

- (SEL)restoreWindowArrangementSelectorAsTabs:(BOOL)asTabs fromDock:(BOOL)fromDock {
    if (fromDock) {
        if (asTabs) {
            return @selector(restoreWindowArrangementAfterDelayAsTabs:);
        } else {
            return @selector(restoreWindowArrangementAfterDelay:);
        }
    } else {
        if (asTabs) {
            return @selector(restoreWindowArrangementAsTabs:);
        } else {
            return @selector(restoreWindowArrangement:);
        }
    }
}

- (void)updateRestoreWindowArrangementsMenu:(NSMenuItem *)menuItem asTabs:(BOOL)asTabs fromDock:(BOOL)fromDock {
    SEL selector = [self restoreWindowArrangementSelectorAsTabs:asTabs fromDock:fromDock];
    [WindowArrangements refreshRestoreArrangementsMenu:menuItem
                                          withSelector:selector
                                       defaultShortcut:kRestoreDefaultWindowArrangementShortcut
                                            identifier:asTabs ? @"Restore Window Arrangement as Tabs" : @"Restore Window Arrangement"];
}

- (NSMenu *)topLevelViewWithIdentifier:(NSString *)identifier {
    NSMenu *appMenu = [NSApp mainMenu];
    // Look up by identifier, not title: titles are localized but identifiers are not.
    NSMenuItem *topLevelMenuItem = [appMenu it_itemWithIdentifier:identifier];
    NSMenu *menu = [topLevelMenuItem submenu];
    return menu;
}

- (void)addMenuItemView:(NSView *)view toMenu:(NSMenu *)menu title:(NSString *)title {
    NSMenuItem *newItem;
    newItem = [[[iTermTabColorMenuItem alloc] initWithTitle:title
                                                     action:@selector(changeTabColorToMenuAction:)
                                              keyEquivalent:@""] autorelease];
    [newItem setView:view];
    [menu addItem:newItem];
}

- (void)newSessionMenu:(NSMenu *)superMenu
                 title:(NSString*)title
              selector:(SEL)selector
       openAllSelector:(SEL)openAllSelector {
    //new window menu
    NSMenuItem *newMenuItem;
    NSMenu *bookmarksMenu;
    newMenuItem = [[NSMenuItem alloc] initWithTitle:title
                                             action:nil
                                      keyEquivalent:@""];
    [superMenu addItem:newMenuItem];
    [newMenuItem release];

    // Create the bookmark submenus for new session
    // Build the bookmark menu
    bookmarksMenu = [[[NSMenu alloc] init] autorelease];

    [[iTermController sharedInstance] addBookmarksToMenu:bookmarksMenu
                                               supermenu:superMenu
                                            withSelector:selector
                                         openAllSelector:openAllSelector
                                              startingAt:0];
    [newMenuItem setSubmenu:bookmarksMenu];
}

- (NSMenu*)bookmarksMenu {
    return bookmarkMenu;
}

- (void)addArrangementsToDockMenu:(NSMenu *)theMenu {
    NSMenuItem *container = [theMenu addItemWithTitle:NSLocalizedStringWithDefaultValue(@"DockMenu.RestoreArrangement", nil, [NSBundle mainBundle], @"Restore Arrangement", @"Dock menu item to restore a window arrangement")
                                               action:nil
                                        keyEquivalent:@""];
    NSMenu *subMenu = [[[NSMenu alloc] init] autorelease];
    [container setSubmenu:subMenu];
    [self updateRestoreWindowArrangementsMenu:container asTabs:NO fromDock:YES];
}

- (void)buildSessionSubmenu:(NSNotification *)aNotification {
    [self updateMaximizePaneMenuItem];

    // build a submenu to select tabs
    PseudoTerminal *currentTerminal = [self currentTerminal];

    if (currentTerminal != [aNotification object] ||
        ![[currentTerminal window] isKeyWindow]) {
        return;
    }

    NSMenu *aMenu = selectTab.submenu;
    PTYTabView *aTabView = [currentTerminal tabView];
    NSArray *tabViewItemArray = [aTabView tabViewItems];
    int i=1;

    // Remove menu items after the session-list separator. Match the separator by
    // identifier rather than "first separator" so that static items (and their own
    // separators) can precede it without being wiped when this submenu is rebuilt.
    __block NSInteger separatorIndex = [selectTab.submenu.itemArray indexOfObjectPassingTest:^BOOL(NSMenuItem * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
        return [obj.identifier isEqualToString:@"SelectTabSessionListSeparator"];
    }];
    if (separatorIndex == NSNotFound) {
        // Fall back to the last separator so previously-added static items survive.
        [selectTab.submenu.itemArray enumerateObjectsUsingBlock:^(NSMenuItem * _Nonnull obj, NSUInteger idx, BOOL * _Nonnull stop) {
            if ([obj isSeparatorItem]) {
                separatorIndex = idx;
            }
        }];
    }
    if (separatorIndex != NSNotFound) {
        while (selectTab.submenu.numberOfItems > separatorIndex + 1) {
            [selectTab.submenu removeItemAtIndex:selectTab.submenu.numberOfItems - 1];
        }
    }

    for (NSTabViewItem *aTabViewItem in tabViewItemArray) {
        PTYTab *aTab = [aTabViewItem identifier];
        NSMenuItem *aMenuItem;

        if ([aTab activeSession]) {
            aMenuItem  = [[NSMenuItem alloc] initWithTitle:[[[aTab activeSession] name] removingHTMLFromTabTitleIfNeeded]
                                                    action:@selector(selectSessionAtIndexAction:)
                                             keyEquivalent:@""];
            [aMenuItem setTag:i-1];
            [aMenu addItem:aMenuItem];
            [aMenuItem release];
        }
        i++;
    }
}

- (void)_removeItemsFromMenu:(NSMenu*)menu {
    while ([menu numberOfItems] > 0) {
        NSMenuItem* item = [menu itemAtIndex:0];
        NSMenu* sub = [item submenu];
        if (sub) {
            [self _removeItemsFromMenu:sub];
        }
        [menu removeItemAtIndex:0];
    }
}

// This is called whenever a tab becomes key or logging starts/stops.
- (void)reloadSessionMenus:(NSNotification *)aNotification {
    [self updateMaximizePaneMenuItem];

    PseudoTerminal *currentTerminal = [self currentTerminal];
    PTYSession* aSession = [aNotification object];

    if (currentTerminal != [[aSession delegate] parentWindow] ||
        ![[currentTerminal window] isKeyWindow]) {
        return;
    }
}

- (IBAction)clearFindString:(id)sender {
    [[iTermFindPasteboard sharedInstance] clearContents];
    [[iTermFindPasteboard sharedInstance] updateObservers:[[[iTermController sharedInstance] currentTerminal] currentSession]
                                      internallyGenerated:YES];
}

#pragma mark - Actions

- (IBAction)findGlobally:(id)sender {
    if (!_globalSearchWindowController) {
        _globalSearchWindowController = [[iTermGlobalSearchWindowController alloc] init];
    }
    [_globalSearchWindowController activate];
}

- (IBAction)promptToConvertTabsToSpacesWhenPasting:(id)sender {
    [iTermPasteHelper togglePromptToConvertTabsToSpacesWhenPasting];
}

- (IBAction)makeDefaultTerminal:(id)sender {
    [[iTermLaunchServices sharedInstance] makeITermDefaultTerminal];
}

- (IBAction)unmakeDefaultTerminal:(id)sender {
    [[iTermLaunchServices sharedInstance] makeTerminalDefaultTerminal];
}

- (void)restoreWindowArrangementAfterDelay:(id)sender {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[iTermController sharedInstance] loadWindowArrangementWithName:[sender title]];
    });
}

- (void)restoreWindowArrangement:(id)sender {
    [[iTermController sharedInstance] loadWindowArrangementWithName:[sender title]];
}

- (void)restoreWindowArrangementAfterDelayAsTabs:(id)sender {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[iTermController sharedInstance] loadWindowArrangementWithName:[sender title] asTabsInTerminal:[[iTermController sharedInstance] currentTerminal]];
    });
}

- (void)restoreWindowArrangementAsTabs:(id)sender {
    [[iTermController sharedInstance] loadWindowArrangementWithName:[sender title] asTabsInTerminal:[[iTermController sharedInstance] currentTerminal]];
}

- (IBAction)togglePinHotkeyWindow:(id)sender {
    iTermProfileHotKey *profileHotkey = self.currentProfileHotkey;
    profileHotkey.autoHides = !profileHotkey.autoHides;
}

- (IBAction)openPasswordManager:(id)sender {
    DLog(@"Menu item selected");
    NSString *name = [[[[iTermController sharedInstance] currentTerminal] currentSession] defaultAccountNameForPasswordManager];
    [self openPasswordManagerToAccountName:name inSession:nil];
}

- (IBAction)openAIChats:(id)sender {
    [[iTermChatWindowController instanceShowingErrors:YES] showChatWindow];
    [[iTermChatWindowController instanceShowingErrors:NO] createNewChatIfNeededWithCurrentSession:iTermController.sharedInstance.currentTerminal.currentSession];
}

- (IBAction)toggleToolbeltTool:(NSMenuItem *)menuItem {
    // The tool name is the identifier's suffix ("Toolbelt.<name>", set in +addToolsToMenu:).
    // Use it rather than the title, which is localized.
    NSString *toolbeltPrefix = @"Toolbelt.";
    NSString *name = [menuItem.identifier hasPrefix:toolbeltPrefix] ? [menuItem.identifier substringFromIndex:toolbeltPrefix.length] : menuItem.title;
    [iTermToolbeltView toggleShouldShowTool:name];
}

- (IBAction)toggleFullScreenTabBar:(id)sender {
    BOOL value = [iTermPreferences boolForKey:kPreferenceKeyShowFullscreenTabBar];
    [iTermPreferences setBool:!value forKey:kPreferenceKeyShowFullscreenTabBar];
    [[NSNotificationCenter defaultCenter] postNotificationName:kShowFullscreenTabsSettingDidChange
                                                        object:nil
                                                      userInfo:nil];
}

- (IBAction)newWindow:(id)sender {
    DLog(@"newWindow: invoked");
    BOOL cancel;
    BOOL tmux = [self possiblyTmuxValueForWindow:YES cancel:&cancel];
    if (!cancel) {
        [[iTermController sharedInstance] newWindow:sender possiblyTmux:tmux];
    }
}

- (IBAction)newWindowWithSameProfile:(id)sender
{
    [[iTermController sharedInstance] newSessionWithSameProfile:sender
                                                      newWindow:YES];
}

- (IBAction)newSessionWithSameProfile:(id)sender
{
    [[iTermController sharedInstance] newSessionWithSameProfile:sender
                                                      newWindow:NO];
}

- (IBAction)newSession:(id)sender {
    // Only change the standard New Tab command. Explicit insertion points
    // and the alternate menu command should keep their original meaning.
    if ([iTermAdvancedSettingsModel newTabsOpenAtEndOfCurrentGroup] &&
        [iTermPreferences boolForKey:kPreferenceKeyNewTabsOpenAtEndOfTabBar] &&
        [[[iTermController sharedInstance] currentTerminal] tryNewTabInCurrentGroup]) {
        return;
    }
    [self newTabAtIndex:nil];
}

- (BOOL)alternateNewSessionShouldOpenAtEnd {
    return ![iTermPreferences boolForKey:kPreferenceKeyNewTabsOpenAtEndOfTabBar];
}

- (IBAction)newSessionAlternate:(id)sender {
    NSNumber *index = nil;
    PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
    if (term) {
        if ([self alternateNewSessionShouldOpenAtEnd]) {
            index = @(term.numberOfTabs);
        } else {
            PTYTab *tab = term.currentTab;
            const NSInteger i = [term indexOfTab:tab];
            if (i == NSNotFound) {
                index = nil;
            } else {
                index = @(i + 1);
            }
        }
    }
    [self newTabAtIndex:index];
}

- (void)newTabAtIndex:(NSNumber *)index {
    // A plain new tab inherits the current tab's group when it lands right
    // after it (see -groupIDToInheritForNewTabAtIndex:). The grouping runs on
    // the exact new session in the creation completion.
    PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
    NSString *groupID = [term groupIDToInheritForNewTabAtIndex:index];
    void (^didMakeSession)(PTYSession *) = nil;
    if (groupID.length > 0) {
        __weak PseudoTerminal *weakTerm = term;
        // This file is not ARC, so the literal must be copied explicitly or
        // it dies at the end of this scope.
        didMakeSession = [[^(PTYSession *session) {
            [weakTerm addTabForSession:session toGroupWithID:groupID];
        } copy] autorelease];
    }
    [self newTabAtIndex:index didMakeSession:didMakeSession];
}

- (void)newTabAtIndex:(NSNumber *)index
       didMakeSession:(void (^)(PTYSession *session))didMakeSession {
    DLog(@"iTermApplicationDelegate newSession:");
    BOOL cancel;
    BOOL tmux = [self possiblyTmuxValueForWindow:NO cancel:&cancel];
    if (cancel) {
        DLog(@"Cancel");
        return;
    }
    [[iTermController sharedInstance] newSession:nil
                                   possiblyTmux:tmux
                                          index:index
                                 didMakeSession:didMakeSession];
}

- (IBAction)arrangeHorizontally:(id)sender
{
    [[iTermController sharedInstance] arrangeHorizontally];
}

- (IBAction)arrangeSplitPanesEvenly:(id)sender {
    [[[[iTermController sharedInstance] currentTerminal] currentTab] arrangeSplitPanesEvenly];
}

- (IBAction)makeScreenshot:(id)sender {
    PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
    if (!term) {
        NSBeep();
        return;
    }

    NSWindow *window = term.window;
    if (!window) {
        NSBeep();
        return;
    }

    PTYTab *tab = [term currentTab];
    PTYSession *liveSession = tab.activeSession;
    if (!liveSession) {
        NSBeep();
        return;
    }

    PTYTextView *liveTextView = liveSession.textview;
    if (!liveTextView) {
        NSBeep();
        return;
    }

    // Enter screenshot mode with synthetic session
    PTYSession *syntheticSession = [tab enterScreenshotModeForSession:liveSession];
    if (!syntheticSession) {
        NSBeep();
        return;
    }

    PTYTextView *textView = syntheticSession.textview;
    if (!textView) {
        [tab exitScreenshotModeForSession:syntheticSession];
        NSBeep();
        return;
    }

    // Get terminal info for line range selection (use synthetic session's text view)
    id<iTermTextDataSource> dataSource = textView.dataSource;
    int totalLines = dataSource.numberOfLines;
    int visibleLines = textView.dataSource.height;
    NSRect visibleRect = textView.enclosingScrollView.documentVisibleRect;
    int firstVisibleLine = (int)(visibleRect.origin.y / textView.lineHeight);
    CGFloat terminalHeight = textView.frame.size.height;

    iTermScreenshotTerminalInfo *terminalInfo =
        [[iTermScreenshotTerminalInfo alloc] initWithTotalLines:totalLines
                                                   visibleLines:visibleLines
                                               firstVisibleLine:firstVisibleLine
                                                     lineHeight:textView.lineHeight
                                                 terminalHeight:terminalHeight
                                                       textView:textView];

    // Show the screenshot panel as a floating panel
    [iTermScreenshotPanel showForSession:syntheticSession
                            terminalInfo:terminalInfo
                                     tab:tab
                              completion:^(NSURL *url) {
        // Always exit screenshot mode when panel closes
        [tab exitScreenshotModeForSession:syntheticSession];

        if (url) {
            // Reveal file in Finder
            [[NSWorkspace sharedWorkspace] activateFileViewerSelectingURLs:@[url]];
        }
    }];
}

- (IBAction)newTmuxWindow:(id)sender {
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        TmuxController *controller = [[term uniqueTmuxControllers] firstObject];
        if (controller) {
            [term newTmuxWindow:nil];
            return;
        }
    }
}

- (IBAction)newTmuxTab:(id)sender {
    for (PseudoTerminal *term in [[iTermController sharedInstance] terminals]) {
        TmuxController *controller = [[term uniqueTmuxControllers] firstObject];
        if (controller) {
            [term newTmuxTab:nil];
            return;
        }
    }
}

- (IBAction)showPrefWindow:(id)sender {
    [iTermSettingsRouter showSettings];
}

- (IBAction)showAndOrderFrontRegardlessPrefWindow:(id)sender {
    [iTermSettingsRouter showSettingsInFrontOfOtherApps];
}

- (IBAction)showBookmarkWindow:(id)sender {
    [NSApp activateIgnoringOtherApps:YES];
    [[iTermProfilesWindowController sharedInstance] showWindow:sender];
}

- (IBAction)pasteFaster:(id)sender
{
    [self changePasteSpeedBy:1.5
                    bytesKey:@"QuickPasteBytesPerCall"
                defaultBytes:iTermQuickPasteBytesPerCallDefaultValue
                    delayKey:@"QuickPasteDelayBetweenCalls"
                defaultDelay:.01];
}

- (IBAction)pasteSlower:(id)sender
{
    [self changePasteSpeedBy:0.66
                    bytesKey:@"QuickPasteBytesPerCall"
                defaultBytes:iTermQuickPasteBytesPerCallDefaultValue
                    delayKey:@"QuickPasteDelayBetweenCalls"
                defaultDelay:.01];
}

- (IBAction)pasteSlowlyFaster:(id)sender
{
    [self changePasteSpeedBy:1.5
                    bytesKey:@"SlowPasteBytesPerCall"
                defaultBytes:16
                    delayKey:@"SlowPasteDelayBetweenCalls"
                defaultDelay:0.125];
}

- (IBAction)pasteSlowlySlower:(id)sender
{
    [self changePasteSpeedBy:0.66
                    bytesKey:@"SlowPasteBytesPerCall"
                defaultBytes:16
                    delayKey:@"SlowPasteDelayBetweenCalls"
                defaultDelay:0.125];
}

- (IBAction)undo:(id)sender {
    // ⌘Z is idiomatic text undo: it undoes the focused editor. Undo Close moved to
    // Shell > Undo Close (⌘⇧T). The first time the user presses ⌘Z while a session
    // they just closed is still restorable, show a one-time notice explaining the
    // change and let them pick what they meant this time.
    __weak __typeof(self) weakSelf = self;
    if ([iTermUndoCloseMigrationWarning maybeShowWithUndoClose:^{ [weakSelf undoCloseSession:nil]; }
                                                   regularUndo:^{ [weakSelf performUndo:sender]; }]) {
        return;
    }
    [self performUndo:sender];
}

- (IBAction)redo:(id)sender {
    [self performRedo:sender];
}

- (void)performUndo:(id)sender {
    [self performUndoRedoSelector:@selector(undo:) sender:sender];
}

- (void)performRedo:(id)sender {
    [self performUndoRedoSelector:@selector(redo:) sender:sender];
}

// Shared Undo/Redo dispatch. A focused text editor owns its own undo stack, so
// drive it directly (NSTextView doesn't respond to undo:/redo:). When the focused
// editor has nothing to do -- or the first responder isn't a text editor -- fall
// through to the key window's responder chain, forwarding to a settings
// controller, a WebKit editing view, or the window's own undo manager. This
// mirrors the First-Responder menu routing this used to rely on (so ⌘Z can still
// undo a settings-table edit while a text field is focused, and ⌘⇧Z still redoes
// in editable web content), while keeping text editors on their private stacks.
- (void)performUndoRedoSelector:(SEL)selector sender:(id)sender {
    const BOOL isUndo = (selector == @selector(undo:));
    NSResponder *firstResponder = [[NSApp keyWindow] firstResponder];
    if ([firstResponder isKindOfClass:[NSText class]]) {
        NSUndoManager *undoManager = firstResponder.undoManager;
        if (isUndo ? undoManager.canUndo : undoManager.canRedo) {
            // Guard against a throwing undo target / NSUndoManager inconsistency.
            // (This never caught the dangling-target EXC_BAD_ACCESS -- the swizzle
            // handles that -- but it does stop NSExceptions from escaping.)
            @try {
                if (isUndo) {
                    [undoManager undo];
                } else {
                    [undoManager redo];
                }
            } @catch (NSException *exception) {
                RLog(@"%@", exception);
            }
            return;
        }
        // Nothing to do in this editor; fall through so e.g. an empty settings
        // text field still defers to its controller's undo.
    }
    NSResponder *responder = [self responderForUndoRedoSelector:selector menuItem:sender];
    if (responder) {
        @try {
            [responder performSelector:selector withObject:sender];
        } @catch (NSException *exception) {
            RLog(@"%@", exception);
        }
        return;
    }
    NSBeep();
}

// The first responder in the key window's chain that can handle `selector` for
// `menuItem`: it must implement the selector, conform to NSMenuItemValidation,
// and validate the item. The validation requirement is what lets us skip an
// NSWindow with an empty undo stack (NSWindow implements undo:/redo: and would
// otherwise swallow the action into its unused default manager) and keep walking
// to a window controller that owns a private undo manager -- e.g. the Smart
// Selection or Context Menu Action prefs panels. The app delegate is not in any
// window's responder chain, so there's no recursion risk. Text editors are
// handled by the caller's NSText branch, not here (NSTextView doesn't implement
// undo:/redo:).
- (NSResponder *)responderForUndoRedoSelector:(SEL)selector menuItem:(NSMenuItem *)menuItem {
    for (NSResponder *responder in [self allResponders]) {
        if ([responder respondsToSelector:selector] &&
            [responder conformsToProtocol:@protocol(NSMenuItemValidation)] &&
            (!menuItem || [(id<NSMenuItemValidation>)responder validateMenuItem:menuItem])) {
            return responder;
        }
    }
    return nil;
}

// Enablement/title for the Undo or Redo menu item, matching the dispatch in
// -performUndoRedoSelector:sender:.
- (BOOL)validateUndoRedoMenuItem:(NSMenuItem *)menuItem
                        selector:(SEL)selector
                  allowMigration:(BOOL)allowMigration {
    const BOOL isUndo = (selector == @selector(undo:));
    NSString *genericTitle = isUndo
        ? NSLocalizedStringWithDefaultValue(@"UndoMenu.Undo", nil, [NSBundle mainBundle], @"Undo", @"Generic Undo menu item title shown when there is nothing specific to undo")
        : NSLocalizedStringWithDefaultValue(@"UndoMenu.Redo", nil, [NSBundle mainBundle], @"Redo", @"Generic Redo menu item title shown when there is nothing specific to redo");

    // The one-time Undo Close migration notice takes the next ⌘Z when pending, so
    // keep the generic title (not "Undo Typing") -- pressing it shows the notice,
    // which offers Regular Undo to perform the pending undo.
    if (allowMigration &&
        !iTermUserDefaults.haveWarnedAboutUndoKeyChange &&
        [[iTermController sharedInstance] hasRestorableSession]) {
        menuItem.title = genericTitle;
        return YES;
    }

    NSResponder *firstResponder = [[NSApp keyWindow] firstResponder];
    if ([firstResponder isKindOfClass:[NSText class]]) {
        NSUndoManager *undoManager = firstResponder.undoManager;
        if (isUndo ? undoManager.canUndo : undoManager.canRedo) {
            menuItem.title = isUndo ? undoManager.undoMenuItemTitle : undoManager.redoMenuItemTitle;
            return YES;
        }
        // else fall through to the forwarded responder.
    }
    menuItem.title = genericTitle;
    // A validating responder further down the chain (settings controller) enables
    // the item; -responderForUndoRedoSelector:menuItem: already required its
    // validateMenuItem: to pass.
    return ([self responderForUndoRedoSelector:selector menuItem:menuItem] != nil);
}

- (IBAction)undoCloseSession:(id)sender {
    // Capture these before restoring, since the restore may change the key
    // window. Used to show a one-time notice that ⌘⇧T now performs Undo Close.
    NSEvent *triggeringEvent = [NSApp currentEvent];
    const BOOL wasFullScreen = [[iTermController sharedInstance] currentTerminal].anyFullScreen;

    iTermController *controller = [iTermController sharedInstance];
    iTermRestorableSession *restorableSession = [controller popRestorableSession];
    if (restorableSession) {
        // Sessions whose undo window ran out are restored from their archives.
        iTermUndoCloseArchives *archives = nil;
        if (restorableSession.archivePathsBySessionGUID.count > 0) {
            archives = [[[iTermUndoCloseArchives alloc] initWithPathsBySessionGUID:restorableSession.archivePathsBySessionGUID] autorelease];
        }
        PseudoTerminal *term;
        PTYTab *tab;

        switch (restorableSession.group) {
            case kiTermRestorableSessionGroupChannel:
                ITAssertWithMessage(NO, @"Channel shouldn't be used for undo");
                break;

            case kiTermRestorableSessionGroupSession:
                // Restore a single session.
                DLog(@"Restore a single session");
                term = [controller terminalWithGuid:restorableSession.terminalGuid];
                if (term) {
                    DLog(@"reuse an existing window");
                    // Reuse an existing window
                    tab = [term tabWithUniqueId:restorableSession.tabUniqueId];
                    if (tab) {
                        // Add to existing tab by destroying and recreating it.
                        [term recreateTab:tab
                          withArrangement:restorableSession.arrangement
                                 sessions:restorableSession.sessions
                                 archives:archives
                                   revive:YES];
                    } else {
                        // Create a new tab and add the session to it.
                        for (PTYSession *session in restorableSession.sessions) {
                            [session revive];
                            [term addRevivedSession:session];
                        }
                        [term addTabsForArchives:archives];
                    }
                } else {
                    DLog(@"Create a new window");
                    // Create a new term and add the session to it.
                    term = [[[PseudoTerminal alloc] initWithSmartLayout:YES
                                                             windowType:iTermWindowDefaultType()
                                                        savedWindowType:iTermWindowDefaultType()
                                                             percentage:(iTermPercentage){ .width = -1, .height = -1 }
                                                                 screen:-1
                                                                profile:nil] autorelease];
                    if (term) {
                        [[iTermController sharedInstance] addTerminalWindow:term];
                        term.terminalGuid = restorableSession.terminalGuid;
                        for (PTYSession *session in restorableSession.sessions) {
                            [session revive];
                            [term addRevivedSession:session];
                        }
                        [term addTabsForArchives:archives];
                        [term fitWindowToTabs];
                    }
                }
                break;

            case kiTermRestorableSessionGroupTab:
                // Restore a tab, possibly with multiple sessions in split panes.
                DLog(@"Restore a tab, possibly with multiple sessions in split panes");
                term = [controller terminalWithGuid:restorableSession.terminalGuid];
                BOOL fitTermToTabs = NO;
                if (!term) {
                    // Create a new window
                    DLog(@"Create a new window");
                    term = [[[PseudoTerminal alloc] initWithSmartLayout:YES
                                                             windowType:iTermWindowDefaultType()
                                                        savedWindowType:iTermWindowDefaultType()
                                                             percentage:(iTermPercentage){ .width = -1, .height = -1 }
                                                                 screen:-1
                                                                profile:nil] autorelease];
                    [[iTermController sharedInstance] addTerminalWindow:term];
                    term.terminalGuid = restorableSession.terminalGuid;
                    fitTermToTabs = YES;
                }
                // Add a tab to it.
                DLog(@"Add a tab to the window");
                [term addTabWithArrangement:restorableSession.arrangement
                                   uniqueId:restorableSession.tabUniqueId
                                   sessions:restorableSession.sessions
                                   archives:archives
                               predecessors:restorableSession.predecessors];
                if (fitTermToTabs) {
                    [term fitWindowToTabs];
                }
                break;

            case kiTermRestorableSessionGroupWindow:
                // Restore a widow.
                DLog(@"Restore a widow");
                term = [PseudoTerminal terminalWithArrangement:restorableSession.arrangement
                                                         named:nil
                                                      sessions:restorableSession.sessions
                                                      archives:archives
                                      forceOpeningHotKeyWindow:YES];
                if (!term) {
                    // -[iTermController addTerminalWindow:] throws on nil.
                    DLog(@"Failed to restore window for undo close");
                    break;
                }
                [[iTermController sharedInstance] addTerminalWindow:term];
                term.terminalGuid = restorableSession.terminalGuid;
                break;
        }

        // Every branch above registers its window with the controller before
        // populating it. If the restore failed to add any tab (for example the
        // session could not be revived), don't leave an empty window behind: it
        // would be invisible, never torn down, and would linger in the
        // controller's terminal list. Besides being a leak, such a phantom
        // confuses consumers that enumerate windows, notably the Python API's
        // focus reporting, which would advertise a selected tab that exists in
        // no window. Closing it here is the only way to deregister it, since
        // removal is driven exclusively by the window close notification.
        if (term && term.numberOfTabs == 0) {
            [[term window] close];
        }
        if (archives) {
            // The entry was removed from saved state's undo close list. Save
            // now that the restored session is in a window to take its place.
            [self saveRestorableState];
        }
    }

    [iTermUndoCloseShortcutChangeWarning maybeShowForTriggeringEvent:triggeringEvent
                                                       wasFullScreen:wasFullScreen];
}

- (IBAction)toggleMultiLinePasteWarning:(NSButton *)sender {
    if (sender.tag == 0) {
        [iTermAdvancedSettingsModel setNoSyncDoNotWarnBeforeMultilinePaste:![iTermAdvancedSettingsModel noSyncDoNotWarnBeforeMultilinePaste]];
    } else if (sender.tag == 1) {
        [iTermAdvancedSettingsModel setPromptForPasteWhenNotAtPrompt:![iTermAdvancedSettingsModel promptForPasteWhenNotAtPrompt]];
    } else if (sender.tag == 2) {
        [iTermAdvancedSettingsModel setNoSyncDoNotWarnBeforePastingOneLineEndingInNewlineAtShellPrompt:![iTermAdvancedSettingsModel noSyncDoNotWarnBeforePastingOneLineEndingInNewlineAtShellPrompt]];
    }
}

- (IBAction)maximizePane:(id)sender {
    [[[iTermController sharedInstance] currentTerminal] toggleMaximizeActivePane];
    [self updateMaximizePaneMenuItem];
}

- (IBAction)toggleUseTransparency:(id)sender {
    [[[iTermController sharedInstance] currentTerminal] toggleUseTransparency:sender];
    [self updateUseTransparencyMenuItem];
}

- (IBAction)toggleDisableTransparencyForActiveWindow:(id)sender {
    const BOOL oldValue = [iTermPreferences boolForKey:kPreferenceKeyDisableTransparencyForKeyWindow];
    [iTermPreferences setBool:!oldValue forKey:kPreferenceKeyDisableTransparencyForKeyWindow];
    [[[NSApp keyWindow] contentView] setNeedsDisplay:YES];
}

- (IBAction)toggleSecureInput:(id)sender {
    [[iTermSecureKeyboardEntryController sharedInstance] toggle];
}

- (IBAction)debugLogging:(id)sender {
    ToggleDebugLogging();
}

- (IBAction)saveRetrospectiveDebugLogs:(id)sender {
    NSString *ring = iTermRetrospectiveLogString();
    if (ring.length == 0) {
        [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"DebugLogs.NoRetrospectiveMessage", nil, [NSBundle mainBundle], @"No retrospective debug logs have been recorded yet.", @"Message when there are no retrospective debug logs")
                                   actions:@[ iTermLocalizedOK() ]
                                 accessory:nil
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"DebugLogs.NoRetrospectiveTitle", nil, [NSBundle mainBundle], @"No Retrospective Logs", @"Title when there are no retrospective debug logs")
                                    window:nil];
        return;
    }
    // Prepend the same header a regular debug log gets (version, screens, window
    // and view hierarchy, pinned messages). No footer: this is a one-time snapshot.
    NSString *log = [iTermDebugLogHeaderString() stringByAppendingString:ring];
    NSSavePanel *panel = [NSSavePanel savePanel];
    // Localization unneeded
    panel.nameFieldStringValue = @"retrospective-debuglog.txt";
    panel.title = NSLocalizedStringWithDefaultValue(@"DebugLogs.SaveRetrospectiveTitle", nil, [NSBundle mainBundle], @"Save Retrospective Debug Logs", @"Save-panel title for retrospective debug logs");
    if ([panel runModal] != NSModalResponseOK || panel.URL == nil) {
        return;
    }
    NSError *error = nil;
    if (![log writeToURL:panel.URL atomically:YES encoding:NSUTF8StringEncoding error:&error]) {
        [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"DebugLogs.SaveFailed", nil, [NSBundle mainBundle], @"Failed to save retrospective debug logs: %@", @"Message that saving retrospective debug logs failed; %@ is the error"), error.localizedDescription]
                                   actions:@[ iTermLocalizedOK() ]
                                 accessory:nil
                                identifier:nil
                               silenceable:kiTermWarningTypePersistent
                                   heading:NSLocalizedStringWithDefaultValue(@"DebugLogs.CouldNotSaveTitle", nil, [NSBundle mainBundle], @"Could Not Save", @"Title when saving retrospective debug logs failed")
                                    window:nil];
    }
}

- (IBAction)showSuppressedAlerts:(id)sender {
    [[iTermSuppressedAlertsWindowController sharedInstance] showWindow:sender];
}

- (IBAction)openQuickly:(id)sender {
    [[iTermOpenQuicklyWindowController sharedInstance] presentWindow];
}

- (IBAction)showAbout:(id)sender {
    [[iTermAboutWindowController sharedInstance] showWindow:self];
}

- (void)clearAllDownloads:(id)sender {
    [[FileTransferManager sharedInstance] removeAllDownloads];
}

- (void)clearAllUploads:(id)sender{
    [[FileTransferManager sharedInstance] removeAllUploads];
}

- (IBAction)showHelp:(id)sender {
    [[NSWorkspace sharedWorkspace] it_openURL:[NSURL URLWithString:@"https://www.iterm2.com/documentation.html"]
                                       target:nil
                                        style:iTermOpenStyleTab
                                       window:nil];
}

- (iTermScriptsMenuController *)scriptsMenuController {
    if (!_scriptsMenuController) {
        _scriptsMenuController = [[iTermScriptsMenuController alloc] initWithMenu:_scriptsMenu];
        _scriptsMenuController.installRuntimeMenuItem = _installPythonRuntime;
    }
    return _scriptsMenuController;
}

- (IBAction)installPythonRuntime:(id)sender {  // Explicit request from menu item
    DLog(@"%@", sender);
    if (![[NSFileManager defaultManager] homeDirectoryDotDir]) {
        DLog(@"Not homeDirectoryDotDir");
        return;
    }
    if ([iTermAdvancedSettingsModel pythonRuntimeUsesUV]) {
        [self installOrCheckUvRuntime];
        return;
    }
    [[iTermPythonRuntimeDownloader sharedInstance] downloadOptionalComponentsIfNeededWithConfirmation:NO
                                                                                        pythonVersion:nil
                                                                            minimumEnvironmentVersion:0
                                                                                   requiredToContinue:NO
                                                                                       withCompletion:
     ^(iTermPythonRuntimeDownloaderStatus status) {
         if (status == iTermPythonRuntimeDownloaderStatusNotNeeded) {
             [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"PythonRuntime.UpToDate", nil, [NSBundle mainBundle], @"You’re up to date!", @"Message shown when the Python runtime is already up to date")
                                        actions:@[ iTermLocalizedOK() ]
                                      accessory:nil
                                     identifier:nil
                                    silenceable:kiTermWarningTypePersistent
                                        heading:NSLocalizedStringWithDefaultValue(@"PythonRuntime.Heading", nil, [NSBundle mainBundle], @"Python Runtime", @"Heading for Python runtime alerts")
                                         window:nil];
         }
     }];
}

// Under the uv gate, the "Install Python Runtime" / "Check for Updated Runtime" menu
// item routes here. If uv is not yet installed, download it (with the existing consent +
// progress UI) and eagerly provision the default-minor shared venv so basic scripts
// later launch offline, mirroring the legacy pre-install. If uv is installed, run a
// user-invoked upgrade check that bypasses the daily throttle and reports the result.
- (void)installOrCheckUvRuntime {
    if ([iTermUvProvisioner isInstalled]) {
        [[iTermUvProvisioner shared] userRequestedUpgradeCheckWithCompletion:^(BOOL ok, NSString *message) {
            [[iTermScriptHistoryEntry globalEntry] addOutput:[message stringByAppendingString:@"\n"] completion:^{}];
            [iTermWarning showWarningWithTitle:message
                                       actions:@[ iTermLocalizedOK() ]
                                     accessory:nil
                                    identifier:nil
                                   silenceable:kiTermWarningTypePersistent
                                       heading:ok ? NSLocalizedStringWithDefaultValue(@"PythonRuntime.Heading", nil, [NSBundle mainBundle], @"Python Runtime", @"Heading for Python runtime alerts") : NSLocalizedStringWithDefaultValue(@"PythonRuntime.UpdateFailedTitle", nil, [NSBundle mainBundle], @"Update Failed", @"Title when checking for a Python runtime update failed")
                                        window:nil];
        }];
        return;
    }
    [[iTermUvProvisioner shared] downloadAndProvisionSharedVenvWithRequestedPythonVersion:[iTermScriptRuntime defaultPythonVersion]
                                                                              completion:^(NSError *error, NSString *python) {
        if (error != nil && [iTermUvProvisioner isCancelationError:error]) {
            // The user declined the download; stay silent.
            return;
        }
        if (error != nil || python == nil) {
            [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PythonRuntime.InstallFailed", nil, [NSBundle mainBundle], @"Could not install the Python runtime: %@", @"Message that the Python runtime could not be installed; %@ is the error"), error.localizedDescription ?: NSLocalizedStringWithDefaultValue(@"PythonRuntime.UnknownError", nil, [NSBundle mainBundle], @"unknown error", @"Fallback text when an error has no description")]
                                       actions:@[ iTermLocalizedOK() ]
                                     accessory:nil
                                    identifier:nil
                                   silenceable:kiTermWarningTypePersistent
                                       heading:NSLocalizedStringWithDefaultValue(@"PythonRuntime.InstallationFailedTitle", nil, [NSBundle mainBundle], @"Installation Failed", @"Title when installing the Python runtime failed")
                                        window:nil];
            return;
        }
        // uv is now installed; retitle the menu item to "Check for Updated Runtime".
        [self.scriptsMenuController updateInstallRuntimeMenuItem];
    }];
}

- (IBAction)installAlreadyDownloadedPythonRuntime:(id)sender {
    __weak NSOpenPanel *panel = [[NSOpenPanel alloc] init];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        if (panel.URL != nil && result == NSModalResponseOK) {
            [[iTermPythonRuntimeDownloader sharedInstance] installPythonEnvironmentFromZip:panel.URL.path
                                                                                completion:^(NSError *error) {
                if (!error) {
                    [iTermWarning showWarningWithTitle:NSLocalizedStringWithDefaultValue(@"PythonRuntime.InstalledSuccessfully", nil, [NSBundle mainBundle], @"Installed successfully!", @"Message shown when the Python runtime installed successfully")
                                               actions:@[ iTermLocalizedOK() ]
                                             accessory:nil
                                            identifier:nil
                                           silenceable:kiTermWarningTypePersistent
                                               heading:NSLocalizedStringWithDefaultValue(@"PythonRuntime.Heading", nil, [NSBundle mainBundle], @"Python Runtime", @"Heading for Python runtime alerts")
                                                window:nil];
                } else {
                    [iTermWarning showWarningWithTitle:error.localizedDescription ?: NSLocalizedStringWithDefaultValue(@"PythonRuntime.UnknownErrorTitle", nil, [NSBundle mainBundle], @"Unknown error", @"Title shown when an error has no description")
                                               actions:@[ iTermLocalizedOK() ]
                                             accessory:nil
                                            identifier:nil
                                           silenceable:kiTermWarningTypePersistent
                                               heading:NSLocalizedStringWithDefaultValue(@"PythonRuntime.InstallErrorHeading", nil, [NSBundle mainBundle], @"Error Installing Python Runtime", @"Heading when installing the Python runtime failed")
                                                window:nil];
                }
            }];
        }
    }];
}

- (IBAction)buildScriptMenu:(id)sender {
    [iTermScriptConsole sharedInstance];
    [self.scriptsMenuController build];
}

- (NSURL *)replBannerURL {
    // The banner is a bundled text resource (it embeds ANSI styling, an OSC 8
    // hyperlink, and a runnable code sample), so it is not a String Catalog string.
    // A localized banner is shipped as repl_banner-<localization>.txt (e.g.
    // repl_banner-pt-BR.txt), matching the app's resolved localization. Fall back to
    // the English repl_banner.txt when the current language has no translated banner.
    // (A cleaner long-term form is to make repl_banner.txt a localized resource in
    // each <lang>.lproj and use NSBundle's localized URLForResource: lookup; that is
    // a project-structure change deferred for now.)
    for (NSString *localization in [[NSBundle mainBundle] preferredLocalizations]) {
        NSString *name = [@"repl_banner-" stringByAppendingString:localization];
        NSURL *url = [[NSBundle mainBundle] URLForResource:name withExtension:@"txt"];
        if (url) {
            return url;
        }
    }
    return [[NSBundle mainBundle] URLForResource:@"repl_banner" withExtension:@"txt"];
}

- (void)launchREPLWithCommand:(NSString *)command arguments:(NSArray<NSString *> *)arguments {
    NSURL *bannerURL = [self replBannerURL];
    NSString *bannerText = [NSString stringWithContentsOfURL:bannerURL encoding:NSUTF8StringEncoding error:nil];
    NSString *cookie = [[iTermWebSocketCookieJar sharedInstance] randomStringForCookie];
    NSString *key = [[NSUUID UUID] UUIDString];
    NSString *identifier = [[iTermAPIConnectionIdentifierController sharedInstance] identifierForKey:key];
    // Localization unneeded
    iTermScriptHistoryEntry *entry = [[[iTermScriptHistoryEntry alloc] initWithName:@"REPL"
                                                                           fullPath:nil
                                                                         identifier:identifier
                                                                          relaunch:nil] autorelease];
    [[iTermScriptHistory sharedInstance] addHistoryEntry:entry];
    NSDictionary *environment = @{ @"ITERM2_COOKIE": cookie,
                                   @"ITERM2_KEY": key };

    [[iTermController sharedInstance] openSingleUseWindowWithCommand:command
                                                           arguments:arguments
                                                              inject:[bannerText dataUsingEncoding:NSUTF8StringEncoding]
                                                         environment:environment
                                                                 pwd:nil
                                                             options:iTermSingleUseWindowOptionsDoNotEscapeArguments
                                                      didMakeSession:nil
                                                          completion:nil];
}

- (IBAction)openREPL:(id)sender {
    DLog(@"%@", sender);
    if (![[NSFileManager defaultManager] homeDirectoryDotDir]) {
        DLog(@"Not homeDirectoryDotDir");
        return;
    }
    if ([iTermAdvancedSettingsModel pythonRuntimeUsesUV]) {
        [[iTermUvProvisioner shared] downloadAndProvisionSharedVenvWithRequestedPythonVersion:[iTermScriptRuntime defaultPythonVersion]
                                                                                  completion:^(NSError *uvError, NSString *sharedPython) {
            if (uvError != nil && [iTermUvProvisioner isCancelationError:uvError]) {
                // The user declined the download; stay silent.
                return;
            }
            NSString *interpreter = sharedPython;
            if (uvError != nil || interpreter == nil) {
                // The default version could not be provisioned (commonly offline). Fall back
                // to any already-provisioned shared venv (they all carry iterm2) rather than
                // failing outright, matching how legacy apython used whatever was installed.
                interpreter = [[iTermUvProvisioner shared] newestProvisionedSharedVenvInterpreter];
            }
            if (interpreter == nil) {
                [iTermWarning showWarningWithTitle:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"PythonRuntime.REPLPrepareFailed", nil, [NSBundle mainBundle], @"Could not prepare the Python environment for the REPL: %@", @"Message that the REPL Python environment could not be prepared; %@ is the error"), uvError.localizedDescription ?: NSLocalizedStringWithDefaultValue(@"PythonRuntime.UnknownError", nil, [NSBundle mainBundle], @"unknown error", @"Fallback text when an error has no description")]
                                           actions:@[ iTermLocalizedOK() ]
                                         accessory:nil
                                        identifier:nil
                                       silenceable:kiTermWarningTypePersistent
                                           heading:NSLocalizedStringWithDefaultValue(@"PythonRuntime.EnvUnavailableTitle", nil, [NSBundle mainBundle], @"Python Environment Unavailable", @"Title when the Python environment for the REPL could not be prepared")
                                            window:nil];
                return;
            }
            if (![iTermAPIHelper sharedInstanceFromExplicitUserAction]) {
                return;
            }
            // A uv venv has no apython shim; the stdlib asyncio REPL provides
            // top-level await.
            [self launchREPLWithCommand:[interpreter stringWithBackslashEscapedShellCharactersIncludingNewlines:YES]
                              arguments:[iTermReplLauncher argumentsWithUsesUV:YES]];
        }];
        return;
    }
    [[iTermPythonRuntimeDownloader sharedInstance] downloadOptionalComponentsIfNeededWithConfirmation:YES
                                                                                        pythonVersion:nil
                                                                            minimumEnvironmentVersion:0
                                                                                   requiredToContinue:YES
                                                                                       withCompletion:
     ^(iTermPythonRuntimeDownloaderStatus status) {
        switch (status) {
            case iTermPythonRuntimeDownloaderStatusRequestedVersionNotFound:
            case iTermPythonRuntimeDownloaderStatusCanceledByUser:
            case iTermPythonRuntimeDownloaderStatusUnknown:
            case iTermPythonRuntimeDownloaderStatusWorking:
            case iTermPythonRuntimeDownloaderStatusError:
                return;
            case iTermPythonRuntimeDownloaderStatusNotNeeded:
            case iTermPythonRuntimeDownloaderStatusDownloaded:
                break;
        }
        if (![iTermAPIHelper sharedInstanceFromExplicitUserAction]) {
            return;
        }
        NSString *apython = [[[[[iTermPythonRuntimeDownloader sharedInstance] pathToStandardPyenvPythonWithPythonVersion:nil] stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"apython"] stringWithBackslashEscapedShellCharactersIncludingNewlines:YES];
        [self launchREPLWithCommand:apython arguments:[iTermReplLauncher argumentsWithUsesUV:NO]];
    }];
}

- (IBAction)removeRecentProfilesFromDockMenu:(id)sender {
    [ProfileDocument removeAllRecents];
}

- (IBAction)openDependencyEditor:(id)sender {
    [[iTermDependencyEditorWindowController sharedInstance] open];
}

- (IBAction)openScriptConsole:(id)sender {
    [[[iTermScriptConsole sharedInstance] window] makeKeyAndOrderFront:nil];
}

- (IBAction)revealScriptsInFinder:(id)sender {
    [_scriptsMenuController revealScriptsInFinder];
}

- (IBAction)exportScript:(id)sender {
    if (![[NSFileManager defaultManager] homeDirectoryDotDir]) {
        return;
    }
    [_scriptsMenuController chooseAndExportScript];
}

- (IBAction)importScript:(id)sender {
    [_scriptsMenuController chooseAndImportScript];
}

- (IBAction)newPythonScript:(id)sender {
    if (![[NSFileManager defaultManager] homeDirectoryDotDir]) {
        return;
    }
    [_scriptsMenuController newPythonScript];
}

- (void)pickArrangement:(void (^)(NSString *path))completion {
    NSOpenPanel *panel = [[NSOpenPanel alloc] init];
    panel.directoryURL = [NSURL fileURLWithPath:NSHomeDirectory()];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = NO;
    panel.allowedContentTypes = @[ [UTType typeWithFilenameExtension:@"iterm2arrangement"] ];
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        if (result == NSModalResponseOK) {
            completion(panel.URL.path);
        }
    }];
}

- (IBAction)importWindowArrangement:(id)sender {
    [self pickArrangement:^(NSString *path) {
        [[iTermController sharedInstance] importWindowArrangementAtPath:path asTabsInTerminal:nil];
    }];
}

- (IBAction)saveWindowArrangement:(id)sender {
    [[iTermController sharedInstance] saveWindowArrangement:YES];
}

- (IBAction)saveCurrentWindowAsArrangement:(id)sender {
    [[iTermController sharedInstance] saveWindowArrangement:NO];
}

// TODO(georgen): Disable "Edit Current Session..." when there are no current sessions.
- (IBAction)editCurrentSession:(id)sender {
    PseudoTerminal* pty = [[iTermController sharedInstance] currentTerminal];
    if (!pty) {
        return;
    }
    [pty editCurrentSession:sender];
}

- (IBAction)toggleUseBackgroundPatternIndicator:(id)sender {
    BOOL value = [self useBackgroundPatternIndicator];
    value = !value;
    [[iTermUserDefaults userDefaults] setBool:value forKey:kUseBackgroundPatternIndicatorKey];
    [[NSNotificationCenter defaultCenter] postNotificationName:kUseBackgroundPatternIndicatorChangedNotification
                                                        object:nil];
}

- (IBAction)enableMarkAlertShowsModalAlert:(id)sender {
    [[iTermUserDefaults userDefaults] setObject:kMarkAlertActionModalAlert forKey:kMarkAlertAction];
}

- (IBAction)enableMarkAlertPostsNotification:(id)sender {
    [[iTermUserDefaults userDefaults] setObject:kMarkAlertActionPostNotification forKey:kMarkAlertAction];
}

- (IBAction)enableMarkAlertRingsBell:(id)sender {
    [[iTermUserDefaults userDefaults] setObject:kMarkAlertActionRingBell
                                              forKey:kMarkAlertAction];
}

- (IBAction)showTipOfTheDay:(id)sender {
    [[iTermTipController sharedInstance] showTip];
}

- (IBAction)openDashboard:(id)sender {
    [[TmuxDashboardController sharedInstance] showWindow:nil];
}

- (NSString *)gpuUnavailableStringForReason:(iTermMetalUnavailableReason)reason {
    return iTermMetalUnavailableReasonDescription(reason);
}

- (IBAction)gpuRendererAvailability:(id)sender {
    PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
    PTYSession *session = [term currentSession];
    PTYTab *tab = [term tabForSession:session];
    // The reason is a complete sentence that says GPU rendering is off and why.
    NSString *message = [self gpuUnavailableStringForReason:tab.metalUnavailableReason];
    if (!message) {
        message = NSLocalizedStringWithDefaultValue(@"GPURenderer.Enabled", nil, [NSBundle mainBundle], @"GPU rendering is enabled for the current session.", @"Message that GPU rendering is enabled");
    }
    [iTermWarning showWarningWithTitle:message
                               actions:@[ iTermLocalizedOK() ]
                             accessory:nil
                            identifier:nil
                           silenceable:kiTermWarningTypePersistent
                               heading:NSLocalizedStringWithDefaultValue(@"GPURenderer.Title", nil, [NSBundle mainBundle], @"GPU Renderer Availability", @"Title of the GPU renderer availability alert")
                                window:nil];
}

- (IBAction)openSourceLicenses:(id)sender {
    NSURL *url = [[NSBundle bundleForClass:self.class] URLForResource:@"Licenses" withExtension:@"txt"];
    [[NSWorkspace sharedWorkspace] it_openURL:url
                                       target:nil
                                        style:iTermOpenStyleTab
                                       window:nil];
}

- (IBAction)loadRecording:(id)sender {
    [iTermRecordingCodec loadRecording];
}

- (IBAction)toggleAlertOnMarksInOffscreenSessions:(id)sender {
    [iTermPreferences setBool:![iTermPreferences boolForKey:kPreferenceKeyAlertOnMarksInOffscreenSessions]
                    forKey:kPreferenceKeyAlertOnMarksInOffscreenSessions];
    [[NSNotificationCenter defaultCenter] postNotificationName:iTermDidToggleAlertOnMarksInOffscreenSessionsNotification object:nil];
}


#pragma mark - Private

- (void)updateProcessType {
    BOOL enableLSUI = [iTermPreferences boolForKey:kPreferenceKeyUIElement];

    if ([iTermPreferences boolForKey:kPreferenceKeyUIElementRequiresHotkeys]) {
        const BOOL onlyHotKeyWindowsOpen = [self.terminals allWithBlock:^BOOL(PseudoTerminal *term) { return term.isHotKeyWindow; }];

        enableLSUI = enableLSUI && onlyHotKeyWindowsOpen;
    }
    
    [[iTermApplication sharedApplication] setIsUIElement:enableLSUI];
}

- (PseudoTerminal *)terminalToOpenFileIn {
    if ([iTermAdvancedSettingsModel openFileInNewWindows]) {
        return nil;
    } else {
        return [self currentTerminal];
    }
}

- (void)updateScreenParametersInAllTerminals {
    // Make sure that all top-of-screen windows are the proper width.
    for (PseudoTerminal* term in [self terminals]) {
        [term screenParametersDidChange];
    }
}

- (iTermProfileHotKey *)currentProfileHotkey {
    PseudoTerminal *term = [[iTermController sharedInstance] currentTerminal];
    return [[iTermHotKeyController sharedInstance] profileHotKeyForWindowController:term];
}

- (BOOL)possiblyTmuxValueForWindow:(BOOL)isWindow cancel:(BOOL *)cancel {
    *cancel = NO;
    static NSString *const legacyKey = @"NoSyncNewWindowOrTabFromTmuxOpensTmux";
    NSString *key;
    if ([iTermWarning identifierIsSilenced:legacyKey]) {
        key = legacyKey;
    } else if (isWindow) {
        key = @"NoSyncNewWindowFromTmuxOpensTmux";
    } else {
        key = @"NoSyncNewTabFromTmuxOpensTmux";
    }

    if ([[[[iTermController sharedInstance] currentTerminal] currentSession] isTmuxClient]) {
        // Use complete per-case sentences rather than injecting a translated "window"/"tab" noun
        // into a translated frame: word order and grammatical agreement do not compose across
        // languages when a noun is substituted into a sentence.
        NSString *heading = isWindow
            ? NSLocalizedStringWithDefaultValue(@"Tmux.OpenKindHeadingWindow", nil, [NSBundle mainBundle], @"What kind of window do you want to open?", @"Heading asking what kind of window to open")
            : NSLocalizedStringWithDefaultValue(@"Tmux.OpenKindHeadingTab", nil, [NSBundle mainBundle], @"What kind of tab do you want to open?", @"Heading asking what kind of tab to open");
        NSString *title = isWindow
            ? NSLocalizedStringWithDefaultValue(@"Tmux.OpenTitleWindow", nil, [NSBundle mainBundle], @"The current session is a tmux session. Would you like to create a new tmux window or use the default profile?", @"Prompt to open a new tmux window or use the default profile")
            : NSLocalizedStringWithDefaultValue(@"Tmux.OpenTitleTab", nil, [NSBundle mainBundle], @"The current session is a tmux session. Would you like to create a new tmux tab or use the default profile?", @"Prompt to open a new tmux tab or use the default profile");
        NSString *tmuxAction = isWindow ? NSLocalizedStringWithDefaultValue(@"Tmux.NewWindowAction", nil, [NSBundle mainBundle], @"New tmux Window", @"Button to create a new tmux window") : NSLocalizedStringWithDefaultValue(@"Tmux.NewTabAction", nil, [NSBundle mainBundle], @"New tmux Tab", @"Button to create a new tmux tab");
        iTermWarningSelection selection = [iTermWarning showWarningWithTitle:title
                                                                     actions:@[ tmuxAction, NSLocalizedStringWithDefaultValue(@"Tmux.UseDefaultProfile", nil, [NSBundle mainBundle], @"Use Default Profile", @"Button to open using the default profile instead of tmux"), iTermLocalizedCancel() ]
                                                                   accessory:nil
                                                                  identifier:key
                                                                 silenceable:kiTermWarningTypePermanentlySilenceable
                                                                     heading:heading
                                                                      window:[[[iTermController sharedInstance] currentTerminal] window]];
        *cancel = (selection == kiTermWarningSelection2);
        return (selection == kiTermWarningSelection0);
    } else {
        return NO;
    }
}

- (void)hideToolTipsInView:(NSView *)aView {
    [aView removeAllToolTips];
    for (NSView *subview in [aView subviews]) {
        [self hideToolTipsInView:subview];
    }
}

- (void)changePasteSpeedBy:(double)factor
                  bytesKey:(NSString *)bytesKey
              defaultBytes:(int)defaultBytes
                  delayKey:(NSString *)delayKey
              defaultDelay:(float)defaultDelay {
    NSUserDefaults *defaults = [iTermUserDefaults userDefaults];
    int bytes = [defaults integerForKey:bytesKey];
    if (!bytes) {
        bytes = defaultBytes;
    }
    float delay = [defaults floatForKey:delayKey];
    if (!delay) {
        delay = defaultDelay;
    }
    bytes *= factor;
    delay /= factor;
    bytes = MAX(1, MIN(1024 * 1024, bytes));
    delay = MAX(0.001, MIN(10, delay));
    [defaults setInteger:bytes forKey:bytesKey];
    [defaults setFloat:delay forKey:delayKey];
    double rate = bytes;
    rate /= delay;

    [ToastWindowController showToastWithMessage:[NSString stringWithFormat:NSLocalizedStringWithDefaultValue(@"Paste.RateToast", nil, [NSBundle mainBundle], @"Pasting at up to %@/sec", @"Toast showing the current paste rate; %@ is a formatted byte count"), [NSString it_formatBytes:rate]]];
}

- (void)hideStuckToolTips {
    if ([iTermAdvancedSettingsModel hideStuckTooltips]) {
        for (NSWindow *window in [NSApp windows]) {
            if ([NSStringFromClass([window class]) isEqualToString:@"NSToolTipPanel"]) {
                [window close];
            }
        }
    }
}

- (void)restoreBuriedSessionsState {
    if (_buriedSessionsState) {
        [[iTermBuriedSessions sharedInstance] restoreFromState:_buriedSessionsState];
        [_buriedSessionsState release];
        _buriedSessionsState = nil;
    }
}

- (NSArray *)allResponders {
    NSMutableArray *responders = [NSMutableArray array];
    NSResponder *responder = [[NSApp keyWindow] firstResponder];
    while (responder) {
        [responders addObject:responder];
        responder = [responder nextResponder];
    }
    return responders;
}

- (void)newSessionInWindowAtIndex:(id)sender {
    [[iTermController sharedInstance] newSessionInWindowAtIndex:sender];
}

#pragma mark - iTermPasswordManagerDelegate

- (void)iTermPasswordManagerEnterPassword:(NSString *)password broadcast:(BOOL)broadcast {
  [[[[iTermController sharedInstance] currentTerminal] currentSession] enterPassword:password];
}

- (BOOL)iTermPasswordManagerCanEnterUserName {
    return YES;
}

- (void)iTermPasswordManagerEnterUserName:(NSString *)username broadcast:(BOOL)broadcast {
    [[[[iTermController sharedInstance] currentTerminal] currentSession] writeTask:[username stringByAppendingString:@"\n"]];
}

- (BOOL)iTermPasswordManagerCanEnterPassword {
  PTYSession *session = [[[iTermController sharedInstance] currentTerminal] currentSession];
  return session && ![session exited];
}

- (BOOL)iTermPasswordManagerCanBroadcast {
    return NO;
}

- (void)currentSessionDidChange {
    [_passwordManagerWindowController update];
    PseudoTerminal *currentWindow = [[iTermController sharedInstance] currentTerminal];
    iTermQuickLookController *quickLookController = currentWindow.currentSession.quickLookController;
    if (quickLookController) {
        QLPreviewPanel *panel = [QLPreviewPanel sharedPreviewPanelIfExists];
        if (panel.currentController == currentWindow) {
            [quickLookController takeControl];
        }
    }
}

- (void)windowDidChangeKeyStatus:(NSNotification *)notification {
    DLog(@"%@:\n%@", notification.name, [NSThread callStackSymbols]);
}

#pragma mark - iTermOrphanServerAdopterDelegate

- (void)orphanServerAdopterOpenSessionForConnection:(iTermGeneralServerConnection)generalConnection
                                           inWindow:(id)desiredWindow
                                         completion:(void (^)(PTYSession *session))completion {
    assert([iTermAdvancedSettingsModel runJobsInServers]);

    void (^makeSession)(NSDictionary * _Nonnull,
                        PseudoTerminal * _Nonnull,
                        void (^ _Nonnull)(PTYSession * _Nonnull)) = ^(NSDictionary *profile,
                                                                      PseudoTerminal *term,
                                                                      void (^didMakeSession)(PTYSession *)) {
        [self makeSessionWithConnection:generalConnection
                       windowController:term
                                profile:profile
                             completion:didMakeSession];
    };

    [iTermSessionLauncher launchBookmark:nil
                              inTerminal:desiredWindow
                                   style:iTermOpenStyleTab
                                 withURL:nil
                        hotkeyWindowType:iTermHotkeyWindowTypeNone
                                 makeKey:NO
                             canActivate:NO
                      respectTabbingMode:NO
                                   index:nil
                                 command:nil
                             makeSession:makeSession
                          didMakeSession:^(PTYSession * _Nonnull session) {
        [session showOrphanAnnouncement];
        completion(session);
    }
                              completion:nil];
}

- (void)orphanServerAdopterOpenSessionForPartialAttachment:(id<iTermPartialAttachment>)partialAttachment
                                                  inWindow:(id)window
                                                completion:(void (^)(PTYSession *))completion {
    assert([iTermAdvancedSettingsModel runJobsInServers]);

    void (^makeSession)(NSDictionary * _Nonnull,
                        PseudoTerminal * _Nonnull,
                        void (^ _Nonnull)(PTYSession * _Nonnull)) =
    ^(NSDictionary * _Nonnull profile,
      PseudoTerminal * _Nonnull term,
      void (^ _Nonnull didMakeSession)(PTYSession * _Nonnull)) {
        [self makeSessionWithPartialAttachment:partialAttachment
                              windowController:term
                                    completion:didMakeSession];
    };

    [iTermSessionLauncher launchBookmark:nil
                              inTerminal:window
                                   style:iTermOpenStyleTab
                                 withURL:nil
                        hotkeyWindowType:iTermHotkeyWindowTypeNone
                                 makeKey:NO
                             canActivate:NO
                      respectTabbingMode:NO
                                   index:nil
                                 command:nil
                             makeSession:makeSession
                          didMakeSession:^(PTYSession * _Nonnull session) {
        [session showOrphanAnnouncement];
        completion(session);
    }
                              completion:nil];
}

- (void)makeSessionWithConnection:(iTermGeneralServerConnection)generalConnection
                 windowController:(PseudoTerminal *)term
                          profile:(Profile *)preferredProfile
                       completion:(void (^)(PTYSession *))didMakeSession {
    Profile *defaultProfile = preferredProfile ?: [[ProfileModel sharedInstance] defaultBookmark];
    PTYSession *session = [[term.sessionFactory newSessionWithProfile:defaultProfile
                                                               parent:nil] autorelease];
    [term addSessionInNewTab:session];
    iTermGeneralServerConnection temp = generalConnection;
    iTermSessionAttachOrLaunchRequest *launchRequest =
    [iTermSessionAttachOrLaunchRequest launchRequestWithSession:session
                                                      canPrompt:NO
                                                     objectType:iTermWindowObject
                                            hasServerConnection:YES
                                               serverConnection:temp
                                                      urlString:nil
                                                   allowURLSubs:NO
                                                    environment:@{}
                                                    customShell:[ITAddressBookMgr customShellForProfile:defaultProfile]
                                                         oldCWD:nil
                                                 forceUseOldCWD:NO
                                                        command:nil
                                                         isUTF8:nil
                                                  substitutions:nil
                                               windowController:term
                                                          ready:^(BOOL ok) { didMakeSession(ok ? session : nil); }
                                                     completion:nil];
    [term.sessionFactory attachOrLaunchWithRequest:launchRequest];
}

- (void)makeSessionWithPartialAttachment:(id<iTermPartialAttachment>)partialAttachment
                        windowController:(PseudoTerminal *)term
                              completion:(void (^)(PTYSession *))didMakeSession {
    Profile *defaultProfile = [[ProfileModel sharedInstance] defaultBookmark];
    PTYSession *session = [[term.sessionFactory newSessionWithProfile:defaultProfile
                                                               parent:nil] autorelease];
    [term addSessionInNewTab:session];
    iTermSessionAttachOrLaunchRequest *launchRequest =
    [iTermSessionAttachOrLaunchRequest launchRequestWithSession:session
                                                      canPrompt:NO
                                                     objectType:iTermWindowObject
                                            hasServerConnection:NO
                                               serverConnection:(iTermGeneralServerConnection){}
                                                      urlString:nil
                                                   allowURLSubs:NO
                                                    environment:@{}
                                                    customShell:[ITAddressBookMgr customShellForProfile:defaultProfile]
                                                         oldCWD:nil
                                                 forceUseOldCWD:NO
                                                        command:nil
                                                         isUTF8:nil
                                                  substitutions:nil
                                               windowController:term
                                                          ready:^(BOOL ok) { didMakeSession(ok ? session : nil); }
                                                     completion:nil];
    launchRequest.partialAttachment = partialAttachment;
    [term.sessionFactory attachOrLaunchWithRequest:launchRequest];
}

#pragma mark - iTermRestorableStateControllerDelegate

- (void)restorableStateDidFinishRequestingRestorations:(iTermRestorableStateController *)sender {
    RLog(@"All restorations requested. Set external restoration complete");
    [PseudoTerminalRestorer runQueuedBlocks];
    [PseudoTerminalRestorer externalRestorationDidComplete];

    if (!iTermRestorableStateController.forceSaveState) {
        // Reset this because it's only meant to be temporary.
        [iTermPreferences setBool:NO forKey:@"NoSyncWindowRestoresWorkspaceAtLaunch"];
    }
}

- (NSArray<NSWindow *> *)restorableStateWindows {
    return [[[iTermController sharedInstance] terminals] mapWithBlock:^id(PseudoTerminal *term) {
        if (term.isHotKeyWindow) {
            return nil;
        }
        return term.window;
    }];
}

- (BOOL)restorableStateWindowNeedsRestoration:(NSWindow *)window {
    PseudoTerminal *term = [PseudoTerminal castFrom:window.delegate];
    if (!term) {
        return NO;
    }
    return [term getAndResetRestorableState];
}

- (void)restorableStateRestoreWithCoder:(NSCoder *)coder
                             identifier:(NSString *)identifier
                             completion:(void (^)(NSWindow * _Nonnull, NSError * _Nonnull))completion {
    DLog(@"Enqueue(1) restoration for window with identifier %@", identifier);
    [_untitledWindowStateMachine didRestoreSomeWindows];
    [PseudoTerminalRestorer restoreWindowWithIdentifier:identifier
                                    pseudoTerminalState:[[[PseudoTerminalState alloc] initWithCoder:coder] autorelease]
                                                 system:NO
                                      completionHandler:completion];
}

- (void)restorableStateRestoreWithRecord:(nonnull iTermEncoderGraphRecord *)record
                              identifier:(nonnull NSString *)identifier
                              completion:(nonnull void (^)(NSWindow *, NSError *))completion {
    DLog(@"Enqueue(2) restoration for window with identifier %@", identifier);
    [_untitledWindowStateMachine didRestoreSomeWindows];
    NSDictionary *dict = [NSDictionary castFrom:record.propertyListValue];
    if (!dict) {
        NSError *error = [[[NSError alloc] initWithDomain:@"com.iterm2.app-delegate" code:1 userInfo:nil] autorelease];
        completion(nil, error);
        return;
    }

    PseudoTerminalState *state = [[PseudoTerminalState alloc] initWithDictionary:dict
                                                            largeContentProvider:record.database];
    DLog(@"Will restore window with state %p", state);
    [PseudoTerminalRestorer restoreWindowWithIdentifier:identifier
                                    pseudoTerminalState:state
                                                 system:NO
                                      completionHandler:^(NSWindow *window, NSError *error) {
        DLog(@"Did restore window with state %p", state);
        [state autorelease];
        if (error || !window) {
            completion(window, error);
            return;
        }
        PseudoTerminal *term = [PseudoTerminal castFrom:window.delegate];
        if (!term) {
            completion(window, error);
            return;
        }
        DLog(@"Call asyncRestoreState for identifier %@", identifier);
        [term asyncRestoreState:state
                        timeout: ^(NSArray *partialAttachments) { [[iTermOrphanServerAdopter sharedInstance] adoptPartialAttachments:partialAttachments]; }
                     completion: ^{
            DLog(@"Async restore finished for identifier %@", identifier);
            completion(window, error);
        }];
    }];
}


- (void)restorableStateEncodeWithCoder:(NSCoder *)coder
                                window:(NSWindow *)window {
    PseudoTerminal *term = [PseudoTerminal castFrom:window.delegate];
    if (!term) {
        return;
    }
    [term window:window willEncodeRestorableState:coder];
    [window encodeRestorableStateWithCoder:coder];
}

// ********
// * NOTE *
// ********
// If you change this also change -application:willEncodeRestorableState:.
- (BOOL)encodeGraphWithEncoder:(iTermGraphEncoder *)encoder {
    // Always re-encoded. It holds hotkey windows and buried sessions, whose live sessions change
    // without invalidating restorable state. The registries below have their own generations, so
    // they still skip when unchanged.
    return [encoder encodeChildWithKey:@"app"
                            identifier:@""
                            generation:iTermGenerationAlwaysEncode
                                 block:^BOOL(iTermGraphEncoder * _Nonnull encoder) {
        DLog(@"app encoding restorable state");
        NSTimeInterval start = [NSDate timeIntervalSinceReferenceDate];
        [encoder encodeChildWithKey:kScreenCharRestorableStateKey
                         identifier:@""
                         generation:ScreenCharGeneration()
                              block:^BOOL(iTermGraphEncoder * _Nonnull subencoder) {
            [subencoder mergeDictionary:ScreenCharEncodedRestorableState()];
            return YES;
        }];

        [encoder encodeChildWithKey:kURLStoreRestorableStateKey
                         identifier:@""
                         generation:[[iTermURLStore sharedInstance] generation]
                              block:^BOOL(iTermGraphEncoder * _Nonnull subencoder) {
            [[iTermURLStore sharedInstance] encodeGraphWithEncoder:subencoder];
            return YES;
        }];

        [encoder encodeChildWithKey:kHotkeyWindowsRestorableStates
                         identifier:@""
                         generation:iTermGenerationAlwaysEncode
                              block:^BOOL(iTermGraphEncoder * _Nonnull subencoder) {
            return [[iTermHotKeyController sharedInstance] encodeGraphWithEncoder:subencoder];
        }];

        [PortholeRegistry.instance encodeAsChildWith:encoder key:kPortholeRestorableStateKey];

        if ([[[iTermBuriedSessions sharedInstance] buriedSessions] count]) {
            // TODO: Why doesn't this encode window content?
            [encoder encodeObject:[[iTermBuriedSessions sharedInstance] restorableState] key:iTermBuriedSessionState];
        }
        NSArray<NSDictionary *> *undoCloseState = [[iTermController sharedInstance] undoCloseRestorableState];
        if (undoCloseState.count) {
            [encoder encodeObject:undoCloseState key:iTermUndoCloseState];
        }
        [encoder encodeObject:@([iTermFocusOrder sharedInstance].highWaterMark)
                          key:kSessionActivityCounterKey];
        DLog(@"Time to save app restorable state: %@",
             @([NSDate timeIntervalSinceReferenceDate] - start));
        return YES;
    }];
}

- (void)restorableStateRestoreApplicationStateWithRecord:(iTermEncoderGraphRecord *)record {
    if (self.isAppleScriptTestApp) {
        DLog(@"Is applescript test app");
        return;
    }
    iTermEncoderGraphRecord *app = [record childRecordWithKey:@"app" identifier:@""];
    if (!app) {
        DLog(@"No app record");
        return;
    }

    iTermEncoderGraphRecord *screenCharRecord = [app childRecordWithKey:kScreenCharRestorableStateKey identifier:@""];
    if (screenCharRecord) {
        ScreenCharSetMinimumGeneration(screenCharRecord.generation);
        NSDictionary *screenCharState = [NSDictionary castFrom:screenCharRecord.propertyListValue];
        if (screenCharState) {
            ScreenCharDecodeRestorableState(screenCharState);
        }
    }

    iTermEncoderGraphRecord *portholeRecord = [app childRecordWithKey:kPortholeRestorableStateKey
                                                           identifier:@""];
    if (portholeRecord) {
        [PortholeRegistry.instance decodeRecord:portholeRecord];
    }

    iTermEncoderGraphRecord *urlStoreRecord = [app childRecordWithKey:kURLStoreRestorableStateKey identifier:@""];
    if (urlStoreRecord) {
        [[iTermURLStore sharedInstance] loadFromGraphRecord:urlStoreRecord];
    }

    iTermEncoderGraphRecord *hotkeyWindowsStates = [app childRecordWithKey:kHotkeyWindowsRestorableStates identifier:@""];
    if (hotkeyWindowsStates) {
        // We have to create the hotkey window now because we need to attach to servers before
        // launch finishes; otherwise any running hotkey window jobs will be treated as orphans.
        const BOOL createdAny = [[iTermHotKeyController sharedInstance] createHiddenWindowsByDecoding:hotkeyWindowsStates];
        if (createdAny && ![iTermPreferences boolForKey:kPreferenceKeyAlwaysOpenWindowAtStartup]) {
            [_untitledWindowStateMachine didRestoreSomeWindows];
        }
    }

    _buriedSessionsState = [[NSArray fromGraphRecord:app withKey:iTermBuriedSessionState] retain];
    // Hand these over right away so a save made before windows finish
    // restoring includes them. Their tabs are looked up on undo.
    [[iTermController sharedInstance] restoreUndoCloseFromState:[NSArray fromGraphRecord:app withKey:iTermUndoCloseState]];

    NSNumber *sessionActivityCounter = [NSNumber fromGraphRecord:app withKey:kSessionActivityCounterKey];
    if (sessionActivityCounter) {
        [[iTermFocusOrder sharedInstance] ratchetToValue:sessionActivityCounter.integerValue];
    }

    if (finishedLaunching_) {
        [self restoreBuriedSessionsState];
    }
    if ([iTermAdvancedSettingsModel logRestorableStateSize]) {
        NSDictionary *dict = @{ kScreenCharRestorableStateKey: screenCharRecord.propertyListValue ?: @{},
                                kPortholeRestorableStateKey: [PortholeRegistry.instance dictionaryValue] ?: @{},
                                kURLStoreRestorableStateKey: urlStoreRecord.propertyListValue ?: @{},
                                iTermBuriedSessionState: _buriedSessionsState ?: @[] };
        NSString *log = [dict sizeInfo];
        [log writeToFile:[NSString stringWithFormat:@"/tmp/statesize.app-%p.txt", self] atomically:NO encoding:NSUTF8StringEncoding error:nil];
    }
    DLog(@"restorableStateRestoreApplicationStateWithRecord: finished");
}

#pragma mark - iTermUntitledWindowStateMachineDelegate

- (void)untitledWindowStateMachineCreateNewWindow:(iTermUntitledWindowStateMachine *)sender {
    RLog(@"untitledWindowStateMachineCreateNewWindow");
    [self newWindow:nil];
}

#pragma mark - NSMenuDelegate

- (void)menuNeedsUpdate:(NSMenu *)menu {
    if (menu == _triggers.submenu) {
        // Remove all tagged items. This includes the last separator and items for triggers.
        while (_triggers.submenu.itemArray.lastObject.tag != 0) {
            [_triggers.submenu removeItemAtIndex:_triggers.submenu.itemArray.count - 1];
        }

        PTYSession *currentSession = [[[iTermController sharedInstance] currentTerminal] currentSession];
        if (!currentSession) {
            return;
        }

        NSArray<iTermTuple<NSString *, NSNumber *> *> *triggers = [currentSession triggerTuples];
        if (triggers.count) {
            [_triggers.submenu addItem:[NSMenuItem separatorItem]];
            _triggers.submenu.itemArray.lastObject.tag = 1;
        }
        [triggers enumerateObjectsUsingBlock:^(iTermTuple<NSString *,NSNumber *> * _Nonnull tuple, NSUInteger idx, BOOL * _Nonnull stop) {
            [_triggers.submenu addItemWithTitle:tuple.firstObject
                                         action:@selector(toggleTriggerEnabled:)
                                  keyEquivalent:@""];
            NSMenuItem *item = _triggers.submenu.itemArray.lastObject;
            item.representedObject = @(idx);
            item.tag = 1;
            item.state = tuple.secondObject.boolValue ? NSControlStateValueOn : NSControlStateValueOff;
            item.target = self;
        }];
    } else if (menu == _namedMarksMenuItem.submenu) {
        [menu removeAllItems];

        // Populate the submenu with dynamic menu items
        PTYSession *currentSession = [[[iTermController sharedInstance] currentTerminal] currentSession];
        NSArray<id<iTermGenericNamedMarkReading>> *namedMarks = [currentSession namedMarks];
        
        // For terminal sessions, sort by namedMarkSort
        // For browser sessions, preserve the database ordering which already sorts current page marks first
        if (![currentSession isBrowserSession]) {
            namedMarks = [namedMarks sortedArrayUsingComparator:^NSComparisonResult(id<VT100ScreenMarkReading> lhs, id<VT100ScreenMarkReading> rhs) {
                return [@(lhs.namedMarkSort) compare:@(rhs.namedMarkSort)];
            }];
        }
        for (id<iTermGenericNamedMarkReading> mark in namedMarks) {
            NSMenuItem *menuItem = [[NSMenuItem alloc] initWithTitle:mark.name ?: NSLocalizedStringWithDefaultValue(@"NamedMarks.Unnamed", nil, [NSBundle mainBundle], @"Unnamed Mark", @"Menu title for a named mark that has no name")
                                                              action:@selector(navigateToNamedMark:)
                                                       keyEquivalent:@""];
            menuItem.representedObject = mark.guid;
            [menu addItem:menuItem];
        }
    }
}

- (void)navigateToNamedMark:(NSMenuItem *)menuItem {
    [[[[iTermController sharedInstance] currentTerminal] currentSession] scrollToMarkWithGUID:menuItem.representedObject ?: @""];
}

- (void)menuWillOpen:(NSMenu *)menu {
    DLog(@"menu will open");
}

- (void)toggleTriggerEnabled:(id)sender {
    [[self firstResponderForMenuItem:sender] it_performNonObjectReturningSelector:_cmd withObject:sender];
}

@end
