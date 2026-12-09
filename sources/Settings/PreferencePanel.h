/*
 **  PreferencePanel.h
 **
 **  Copyright (c) 2002, 2003
 **
 **  Author: Fabian, Ujwal S. Setlur
 **
 **  Project: iTerm
 **
 **  Description: Implements the model and controller for the preference panel.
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

#import <Cocoa/Cocoa.h>
#import "FutureMethods.h"
#import "ProfileModel.h"
#import "ProfileListView.h"
#import "PTYTextViewDataSource.h"
#import "SmartSelectionController.h"
#import "TriggerController.h"
#import "WindowArrangements.h"

@class iTermPreferencesSearchDocument;
@protocol iTermSearchableViewController;

NS_ASSUME_NONNULL_BEGIN

extern NSString *const kRefreshTerminalNotification;
extern NSString *const kUpdateLabelsNotification;
extern NSString *const kPreferencePanelDidUpdateProfileFields;
extern NSString *const kSessionProfileDidChange;  // Posted by a session when it changes to update the Get Info window.
extern NSString *const kPreferencePanelDidLoadNotification;
extern NSString *const kPreferencePanelWillCloseNotification;

// All profiles should be reloaded.
extern NSString *const kReloadAllProfiles;

CGFloat iTermPreferencePanelGetWindowMinimumWidth(BOOL session);

// Constants for KEY_PROMPT_CLOSE
// Never prompt on close
#define PROMPT_NEVER 0
// Always prompt on close
#define PROMPT_ALWAYS 1
// Prompt on close if jobs (excluding some in a list) are running.
#define PROMPT_EX_JOBS 2

@class iTermController;
@class iTermSemanticHistoryPrefsController;
@class iTermShortcutInputView;
@protocol iTermSessionScope;
@class iTermSetting;
@class PreferenceInfo;
@class SmartSelectionController;
@class TriggerController;

void LoadPrefsFromCustomFolder(void);

@protocol iTermPrefsPanelDelegate<NSObject>
- (void)prefsPanelDidChangeFrameTo:(NSRect)newFrame;
- (void)responderWillBecomeFirstResponder:(nullable NSResponder *)responder;
@end

@interface iTermPrefsPanel : NSPanel
@property (nonatomic, weak) id<iTermPrefsPanelDelegate> prefsPanelDelegate;
@end

@interface PreferencePanel : NSWindowController <
    ProfileListViewDelegate,
    NSTokenFieldDelegate,
    NSWindowDelegate,
    NSMenuDelegate>

@property(nonatomic, readonly, nullable) NSString *currentProfileGuid;

// Returns the window if the pref panel is loaded or nil if not.
@property(nonatomic, readonly, nullable) NSWindow *windowIfLoaded;

+ (instancetype)sharedInstance;
+ (instancetype)sessionsInstance;

- (instancetype)initWithProfileModel:(ProfileModel *)model
              editCurrentSessionMode:(BOOL)editCurrentSessionMode;

- (void)openToProfileWithGuid:(NSString *)guid
             selectGeneralTab:(BOOL)selectGeneralTab
                         tmux:(BOOL)tmux
                        scope:(iTermVariableScope<iTermSessionScope> * _Nullable)scope
                   showWindow:(BOOL)show;

- (IBAction)showGlobalTabView:(id _Nullable)sender;
- (IBAction)showAppearanceTabView:(id _Nullable)sender;
- (IBAction)showProfilesTabView:(id _Nullable)sender;
- (IBAction)showKeyboardTabView:(id _Nullable)sender;
- (IBAction)showArrangementsTabView:(id _Nullable)sender;
- (IBAction)showMouseTabView:(id _Nullable)sender;
- (IBAction)showAdvancedTabView:(id _Nullable)sender;
- (IBAction)showShortcutsTabView:(id _Nullable)sender;

- (void)underlyingProfileDidChange;

- (WindowArrangements *)arrangements;
- (void)run;
- (iTermShortcutInputView *)hotkeyField;

- (void)selectProfilesTab;

// Go to the profiles tab, go to its Keys sub-tab, and open the Hotkey window panel.
- (void)configureHotkeyForProfile:(Profile *)profile;
// A nil identifier opens the status bar settings without editing a component.
- (void)openToProfileWithGuid:(NSString *)guid
andEditComponentWithIdentifier:(NSString * _Nullable)identifier
                         tmux:(BOOL)tmux
                        scope:(iTermVariableScope<iTermSessionScope> *)scope;

- (void)openToProfileWithGuid:(NSString *)guid
                          key:(NSString *)key;

- (void)openToPreferenceWithKey:(NSString *)key;
- (NSArray<iTermSetting *> *)allSettings;

// For the new Settings window's search, which uses this window's index. These load the window
// (without showing it) if it isn't loaded.
- (NSArray<iTermPreferencesSearchDocument *> *)searchDocumentsMatchingQuery:(NSString *)query
                                                        allowedProfileTypes:(ProfileType)profileTypes;
- (NSArray<iTermPreferencesSearchDocument *> *)allSearchDocuments;
- (nullable id<iTermSearchableViewController>)viewControllerForDocumentOwnerIdentifier:(NSString *)ownerIdentifier;
// For the new Settings window's profile list: a bulk copy window copying from a profile, with the
// profile panes' categories and keys. Loads the window (without showing it).
- (nullable NSWindowController *)bulkCopyControllerForProfileWithGuid:(NSString *)guid;

#if ITERM_DEBUG
// Debug-only: walk every tab/sub-tab and log controls whose localized text is
// truncated in the current UI locale (see iTermSettingsTruncationChecker).
- (void)debugCheckControlTruncation;
#endif
- (BOOL)toggleSetting:(NSString * _Nullable)key;
- (BOOL)toggleProfileSetting:(NSString * _Nullable)key;
// Rebuilds the search field's options menu, which offers switching to the new Settings window
// once it's been used.
- (void)updateSearchOptionsMenu;

@end

NS_ASSUME_NONNULL_END
