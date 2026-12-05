#import <Cocoa/Cocoa.h>

#import "Autocomplete.h"
#import "FutureMethods.h"
#import "ITAddressBookMgr.h"
#import "iTermAPIHelper.h"
#import "iTermBroadcastInputHelper.h"
#import "iTermController.h"
#import "iTermInstantReplayWindowController.h"
#import "iTermPresentationController.h"
#import "iTermPopupWindowController.h"
#import "iTermToolbeltView.h"
#import "iTermWeakReference.h"
#import "PasteboardHistory.h"
#import "ProfileListView.h"
#import "PSMTabBarControl.h"
#import "PTYTabView.h"
#import "PTYWindow.h"
#import "WindowControllerInterface.h"
#import "iTermSessionRestorationStatusProtocol.h"

#include "iTermFileDescriptorClient.h"

@class PTYSession;
@class PSMTabBarControl;
@class iTermTabBarSearchController;
@class TabColorPickerState;
@class iTermBrowserWebView;
@class iTermPromptOnCloseReason;
@class iTermUndoCloseArchives;
@class iTermSessionFactory;
@class iTermToolbeltView;
@protocol iTermLargeContentProvider;
@protocol iTermWindowScope;
@class iTermController;
@class iTermTerminalWindowSizeHelper;
@class PseudoTerminalState;
@class PTYTab;
@class TmuxController;
@class WKWebViewConfiguration;

// Posted when a new window controller is created. It's not ready to use at this point, though.
extern NSString *const kTerminalWindowControllerWasCreatedNotification;

extern NSString *const kCurrentSessionDidChange;

extern NSString *const iTermDidDecodeWindowRestorableStateNotification;

extern NSString *const iTermTabDidChangePositionInWindowNotification;

extern NSString *const iTermSelectedTabDidChange;
extern NSString *const iTermWindowDidCloseNotification;
extern NSString *const iTermTabDidCloseNotification;
extern NSString *const iTermDidCreateTerminalWindowNotification;
// In a window's saved initial profile: the GUID of the profile whose rich tab
// content settings the window follows.
extern NSString *const iTermTabContentFollowedProfileGUIDKey;

// This class is 1:1 with windows. It controls the tabs, the window's fullscreen
// status, and coordinates resizing of sessions (either session-initiated
// or window-initiated).
@protocol PSMPUAFontProvider;

@interface PseudoTerminal : NSWindowController <
  iTermInstantReplayDelegate,
  iTermPresentationControllerManagedWindowController,
  iTermSessionRestorationStatusProtocol,
  iTermSubscribable,
  iTermWeaklyReferenceable,
  iTermWindowController,
  NSWindowDelegate,
  PSMTabBarControlDelegate,
  PSMTabViewDelegate,
  PSMPUAFontProvider,
  PTYWindowDelegateProtocol,
  WindowControllerInterface>

// Is this window in the process of becoming fullscreen?
// Used to make restoring fullscreen windows work on 10.11.
- (BOOL)togglingLionFullScreen;

// What kind of hotkey window this is, if any.
@property(nonatomic, assign) iTermHotkeyWindowType hotkeyWindowType;

// A unique string for this window. Used for tmux to remember which window
// a tmux window should be opened in as a tab. A window restored from a
// saved arrangement will also restore its guid. Also used for restoring sessions via "Undo" into
// the window they were originally in. Assignable because when you undo closing a window, the guid
// needs to be restored.
@property(nonatomic, copy) NSString *terminalGuid;

// Indicates if the window is fully initialized.
@property(nonatomic, readonly) BOOL windowInitialized;

// If the window is "anchored" to a screen, this returns that screen. Otherwise, it returns the
// current screen. If the window doesn't have a current screen, it returns the
// preferred screen from the profile. If headless, this returns nil. Consider
// this the preferred screen.
@property(nonatomic, readonly) NSScreen *screen;

// Are we in the process of restoring a window with NSWindowRestoration? If so, do not order
// the window as it may be minimized (issue 5258)
@property(nonatomic) BOOL restoringWindow;

// Set to YES when the window has been created but window:didDecodeRestorableState: hasn't been
// called yet.
@property(nonatomic) BOOL restorableStateDecodePending;

// Used only by hotkey windows. Indicate if it should move to the active space when opening.
@property (nonatomic, readonly) iTermProfileSpaceSetting spaceSetting;

@property(nonatomic, readonly) BOOL hasBeenKeySinceActivation;

@property(nonatomic, readonly) iTermSessionFactory *sessionFactory;
@property(nonatomic, readonly) int number;
@property(nonatomic, readonly) Profile *initialProfile;
// The GUID of the profile whose rich tab content settings this window uses, or
// nil if it has none yet.
@property(nonatomic, readonly) NSString *richTabContentProfileGUID;
@property(nonatomic, readonly) iTermVariableScope<iTermWindowScope> *scope;
@property(nonatomic, readonly) NSWindowCollectionBehavior desiredWindowCollectionBehavior;
@property(nonatomic, readonly) BOOL isReplacingWindow;
@property(nonatomic, readonly) BOOL closing;
@property(nonatomic, strong) iTermPromise *fullScreenPromise;
@property(nonatomic, strong) id<iTermPromiseSeal> fullScreenEnteredSeal;
@property(nonatomic) BOOL automaticallySelectNewTabs;

// If YES (the default), inserting a new tab orders its window to the front.
// Set to NO to create tabs in the background without raising the window. A
// brand-new window (its first tab) is still ordered front regardless.
@property(nonatomic) BOOL automaticallyOrderFrontNewTabs;

// Whether Settings > Appearance > Windows > “Hide title bar and window buttons” removed this
// window’s title bar, as opposed to its profile or the Window > Style menu.
@property(nonatomic) BOOL titleBarHiddenBySetting;

// The window type the setting replaced with No Title Bar. Only meaningful while
// titleBarHiddenBySetting is YES. Turning the setting off restores it.
@property(nonatomic) iTermWindowType windowTypeBeforeHidingTitleBar;

// A change to the setting that could not be applied yet because the window is full screen or
// minimized. It is applied when the window leaves that state.
@property(nonatomic) BOOL hideTitleBarSettingChangePending;

@property(nonatomic, readonly) iTermTerminalWindowSizeHelper *windowSizeHelper;

// Tab whose color is being changed via the color picker.
@property(nonatomic, weak) NSTabViewItem *tabViewItemForColorPicker;
// Non-nil while the color picker is targeting a tab group (its members' color)
// rather than a single tab. When set, color changes apply to the whole group.
@property(nonatomic, copy) NSString *tabGroupIDForColorPicker;
// Set the given color on every member of a tab group (the color rides the
// tabs). A nil color clears it (the chip falls back to its default).
- (void)setTabGroupColor:(NSColor *)color forGroupID:(NSString *)groupID;
// Member tabs of the given group, in tab order.
- (NSArray<PTYTab *> *)tabsInGroup:(NSString *)groupID;

// Python API tab-group mutators, invoked by iTermTabGroupBuiltInFunctions once
// it has resolved which window hosts the group. They take a hex color string
// (empty means "pick the next palette color") and a collapsed flag as an
// NSNumber, and call completion(result, error). Kept window-scoped here so the
// contiguity/relayout side effects run against the hosting window.
- (void)apiSetTabGroupNameWithCompletion:(void (^)(id, NSError *))completion
                                group_id:(NSString *)groupID
                                    name:(NSString *)name;
- (void)apiSetTabGroupColorWithCompletion:(void (^)(id, NSError *))completion
                                 group_id:(NSString *)groupID
                                    color:(NSString *)colorString;
- (void)apiSetTabGroupCollapsedWithCompletion:(void (^)(id, NSError *))completion
                                     group_id:(NSString *)groupID
                                    collapsed:(NSNumber *)collapsed;
// An empty parent_group_id makes the group top-level.
- (void)apiSetTabGroupParentWithCompletion:(void (^)(id, NSError *))completion
                                  group_id:(NSString *)groupID
                           parent_group_id:(NSString *)parentGroupID;

// Put every tab in `tabs` into one brand-new tab group named `name`. A tab
// that already belonged to a group is moved out of it into the new group.
// The members are brought together into one contiguous block. No-op for fewer
// than two tabs. Used by workgroups to gather the initial tab plus every tab
// spawned at entry into a single group.
- (void)groupTabs:(NSArray<PTYTab *> *)tabs withName:(NSString *)name;
// Moves one tab into a new top-level group (as New Group does after asking for
// a name) and returns the group's id.
- (NSString *)addTab:(PTYTab *)theTab toNewGroupWithName:(NSString *)name;

// Snapshot / restore a tab's group membership (id/name/color/collapsed).
// Used to revert the entry tab's grouping when a workgroup exits. A snapshot
// with a null id restores to "no group", dissolving a one-member leftover.
// Keyed by tab so the snapshot survives the original session terminating.
- (NSDictionary *)tabGroupSnapshotForTab:(PTYTab *)tab;
- (void)restoreTabGroupSnapshot:(NSDictionary *)snapshot forTab:(PTYTab *)tab;
// YES if the tab's current group is the one the snapshot recorded (unchanged
// since capture). Lets callers test "did grouping touch this tab" without
// depending on the snapshot's internal shape.
- (BOOL)tabGroupSnapshot:(NSDictionary *)snapshot describesCurrentGroupOfTab:(PTYTab *)tab;
// For a tab just restored from an arrangement (undo close): drops a group that
// now lives in another window and a parent link that is no longer valid, then
// adopts the group's current definition.
- (void)validateRestoredTabGroupOfTab:(PTYTab *)tab;
// Put `tab` in the group `groupID`. The definition is used only if no other tab in this window is
// in that group yet; otherwise the tab adopts the existing members’ definition. Does nothing if
// another window hosts the group. Used to restore the groups of tmux tabs on attach.
// Normally a collapsed group expands if it ends up holding the active tab. While restoring many
// tabs, the active tab is just whichever opened last, so pass deferExpansion=YES and call
// -settleTabGroupsAfterDeferredExpansion once they have all been added.
// A non-nil parentGroupID nests the group in that top-level group, unless the parent lives in
// another window or is a sub-group itself, in which case the group is top-level.
- (void)addTab:(PTYTab *)tab
toTabGroupWithID:(NSString *)groupID
          name:(NSString *)name
         color:(NSColor *)color
     collapsed:(BOOL)collapsed
 parentGroupID:(NSString *)parentGroupID
    parentName:(NSString *)parentName
   parentColor:(NSColor *)parentColor
parentCollapsed:(BOOL)parentCollapsed
deferringExpansion:(BOOL)deferExpansion;
// Restores the invariant that the active tab is not in a collapsed group, preferring to move the
// selection out of the group over expanding it.
- (void)settleTabGroupsAfterDeferredExpansion;

// The group a plain "new tab" at `index` (nil for the default position) should
// inherit: the current tab's group, but only when the new tab will land
// immediately after it. Returns nil when there is nothing to inherit.
- (NSString *)groupIDToInheritForNewTabAtIndex:(NSNumber *)index;

// Add the just-created tab hosting `session` to the tab group `groupID`.
// Intended to run from a new-tab creation completion. No-op for an empty
// groupID or a session with no tab in this window.
- (void)addTabForSession:(PTYSession *)session toGroupWithID:(NSString *)groupID;

// Mutable state for the tab color picker (popover, debounce timer, etc.).
@property(nonatomic, strong) TabColorPickerState *tabColorPickerState;

// Draws a mock-up of a window arrangement into the current graphics context.
// |frames| gives an array of NSValue's having NSRect values for each screen,
// giving the screens' coordinates in the model.
+ (void)drawArrangementPreview:(NSDictionary*)terminalArrangement
                  screenFrames:(NSArray *)frames
                          dark:(BOOL)dark;

// Returns a new terminal window restored from an arrangement, but with no
// tabs/sessions. May return nil.
// forceOpeningHotKeyWindow means open the window even if there is already a hotkey window with the
// specified profile, or the arrangement is defective in specifying details of the hotkey window.
+ (PseudoTerminal *)bareTerminalWithArrangement:(NSDictionary *)arrangement
                       forceOpeningHotKeyWindow:(BOOL)force
                                      restoring:(BOOL)restoring;

// Returns a new terminal window restored from an arrangement, with
// tabs/sessions also restored. May return nil.
// forceOpeningHotKeyWindow means open the window even if there is already a hotkey window with the
// specified profile, or the arrangement is defective in specifying details of the hotkey window.
+ (PseudoTerminal *)terminalWithArrangement:(NSDictionary *)arrangement
                                      named:(NSString *)arrangementName
                   forceOpeningHotKeyWindow:(BOOL)force;

+ (instancetype)terminalWithArrangement:(NSDictionary *)arrangement
                                  named:(NSString *)arrangementName
                               sessions:(NSArray *)sessions
                               archives:(iTermUndoCloseArchives *)archives
               forceOpeningHotKeyWindow:(BOOL)force;

// Register all sessions in the window's arrangement so their contents can be
// rescued later if the window is created from a saved arrangement. Called
// during state restoration.
+ (void)registerSessionsInArrangement:(NSDictionary *)arrangement;

// If the key window is fullscreen (or is becoming fullscreen) then a new
// normal window will automatically become fullscreen. This has to do with Lion
// fullscreen only.
+ (BOOL)willAutoFullScreenNewWindow;

// Is any window toggling or about to toggle lion fullscreen?
+ (BOOL)anyWindowIsEnteringLionFullScreen;

// Will the arrangement open a Lion fullscreen window?
+ (BOOL)arrangementIsLionFullScreen:(NSDictionary *)arrangement;

+ (void)performWhenWindowCreationIsSafeForLionFullScreen:(BOOL)lionFullScreen
                                                   block:(void (^)(void))block;

// Initialize a new PseudoTerminal.
// smartLayout: If true then position windows using the "smart layout"
//   algorithm.
// windowType: Describes constraints on the window's initial frame and border, and more.
// screen: An index into [NSScreen screens], or -1 to let the system pick a
//   screen.
- (instancetype)initWithSmartLayout:(BOOL)smartLayout
                         windowType:(iTermWindowType)windowType
                    savedWindowType:(iTermWindowType)savedWindowType
                         percentage:(iTermPercentage)percentage
                             screen:(int)screenIndex
                            profile:(Profile *)profile;

// isHotkey indicates if this is a hotkey window, which receives special
// treatment and must be unique.
- (instancetype)initWithSmartLayout:(BOOL)smartLayout
                         windowType:(iTermWindowType)windowType
                    savedWindowType:(iTermWindowType)savedWindowType
                         percentage:(iTermPercentage)percentage
                             screen:(int)screenNumber
                   hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
                            profile:(Profile *)profile;

// If a PseudoTerminal is created with -init (such as happens with AppleScript)
// this must be called before it is used.
- (void)finishInitializationWithSmartLayout:(BOOL)smartLayout
                                 windowType:(iTermWindowType)windowType
                            savedWindowType:(iTermWindowType)savedWindowType
                                 percentage:(iTermPercentage)percentage
                                     screen:(int)screenNumber
                                   hotkeyWindowType:(iTermHotkeyWindowType)hotkeyWindowType
                                    profile:(Profile *)profile;

- (PTYTab *)tabWithUniqueId:(int)uniqueId;

// Sets the window frame. Value should have an NSRect value.
- (void)setFrameValue:(NSValue *)value;

// The PTYWindow for this controller.
- (__kindof iTermTerminalWindow *)ptyWindow;

// Fix the window frame for fullscreen, top, bottom windows.
- (void)canonicalizeWindowFrame;

// Make the tab at [sender tag] the foreground tab.
- (void)selectSessionAtIndexAction:(id)sender;

// A unique number for this window assigned by finishInitializationWithSmartLayout.
- (NSString *)terminalGuid;

// Miniaturizes the window and marks it as a hide-after-opening window (which
// will be saved in window arrangements).
- (void)hideAfterOpening;

// Is there a saved scroll position?
- (BOOL)hasSavedScrollPosition;

// Set the window title to 'title'.
- (void)setWindowTitle:(NSString *)title subtitle:(NSString *)subtitle;

// Sessions in the broadcast group.
- (NSArray *)broadcastSessions;

// Enter full screen mode in the next mainloop.
- (void)delayedEnterFullscreen;

// Toggle non-Lion fullscreen mode.
- (void)toggleTraditionalFullScreenMode;

// Should the tab bar be shown?
- (BOOL)tabBarShouldBeVisible;

// If n tabs were added, should the tab bar then be shown?
- (BOOL)tabBarShouldBeVisibleWithAdditionalTabs:(int)n;

// Open the session preference panel.
- (void)editCurrentSession:(id)sender;

// Are we in in IR?
- (BOOL)inInstantReplay;

// Move backward/forward in time by one frame.
- (void)irAdvance:(int)dir;

// Does any session want to be prompted for closing?
- (iTermPromptOnCloseReason *)promptOnCloseReason;

// Accessor for toolbelt view.
- (iTermToolbeltView *)toolbelt;

// Tries to grow (or shrink, for negative values) the toolbelt. Returns the amount it was actually
// grown by, in case it hits a limit.
- (CGFloat)growToolbeltBy:(CGFloat)diff;

- (void)refreshTools;

// Returns true if an init... method was already called.
- (BOOL)isInitialized;

// Fill in a path with the tabbar color.
- (void)fillPath:(NSBezierPath*)path;

// If excludeTmux is NO, then this is just like fitWindowToTabs. Otherwise, we
// resize the window to be just large enough to fit the largest tab without
// changing session sizes, but ignore tmux tabs when looking for the largest
// tab (assuming that a pending resize has been sent to the server, this lets
// you anticipate its response). Does nothing if all tabs are tmux tabs.
- (void)fitWindowToTabsExcludingTmuxTabs:(BOOL)excludeTmux;

// Show or hide as needed for current session.
- (void)showOrHideInstantReplayBar;

// Maximize or unmaximize the active pane
- (void)toggleMaximizeActivePane;

// Return the smallest allowable width for this terminal.
- (float)minWidth;

// Window > Lock Size and Window > Lock Location.
@property(nonatomic, readonly) BOOL sizeLocked;
@property(nonatomic, readonly) BOOL locationLocked;

+ (BOOL)arrangement:(NSDictionary *)arrangement
         passesTest:(BOOL (^NS_NOESCAPE)(NSDictionary *candidate))closure;
+ (NSDictionary *)modifiedArrangement:(NSDictionary *)arrangement
                              mutator:(NSDictionary *(^)(NSDictionary *))mutator;
+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
             replacingProfileWithGUID:(NSString *)badGuid
                          withProfile:(Profile *)goodProfile;
+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
     replacingOldCWDOfSessionWithGUID:(NSString *)guid
                           withOldCWD:(NSString *)replacementOldCWD;
+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                  settingCustomLocale:(NSString *)lang;
+ (NSDictionary *)repairedArrangement:(NSDictionary *)arrangement
                       profileMutator:(Profile *(^)(Profile *))profileMutator;

+ (NSDictionary *)arrangementForSessionWithGUID:(NSString *)sessionGUID
                            inWindowArrangement:(NSDictionary *)arrangement;

// Load an arrangement into an empty window.
- (BOOL)loadArrangement:(NSDictionary *)arrangement named:(NSString *)arrangementName;

// Load just the tabs into this window.
- (BOOL)restoreTabsFromArrangement:(NSDictionary *)arrangement
                             named:(NSString *)arrangementName
                          sessions:(NSArray<PTYSession *> *)sessions
                partialAttachments:(NSDictionary *)partialAttachments
              largeContentProvider:(id<iTermLargeContentProvider>)largeContentProvider;

// Returns the arrangement for this window.
- (NSDictionary*)arrangement;

// Returns the arrangement for this window, optionally excluding tmux tabs.
- (NSDictionary *)arrangementExcludingTmuxTabs:(BOOL)excludeTmux
                             includingContents:(BOOL)includeContents;
- (NSDictionary *)arrangementWithSession:(PTYSession *)session;
+ (NSDictionary *)arrangementWithSession:(PTYSession *)session;

// The arrangement Window > Duplicate Window opens. Unlike -arrangement, it leaves out state that
// belongs to this window alone, such as Lock Location.
- (NSDictionary *)arrangementForDuplicateWindow;

// All tabs in this window.
- (NSArray<PTYTab *> *)tabs;

// Call after changing the tab order (or a tab's pinned/group state) to repair the
// tab-group contiguity invariant and re-push membership to the tab bar.
- (void)tabsDidReorder;
// Gives the tab bar every tab's progress.
- (void)updateTabProgress;
// Whether the tab bar's search field is being typed in.
- (BOOL)tabBarSearchFieldHasFocus;
// Whether the tab bar's search has a query, so it hides tabs that don't match.
- (BOOL)isSearchingTabBar;
// Whether the tab bar shows tabs in an order other than the window's: grouped
// by status or directory, or sorted.
- (BOOL)tabBarIsSorted;

// The vertical tab bar's search field and order button, or nil if the bar
// hasn't shown them.
@property(nonatomic, readonly) iTermTabBarSearchController *tabBarSearchController;

// Updates the window when screen parameters (number of screens, resolutions,
// etc.) change.
- (void)screenParametersDidChange;

// Called the instant the displays change, before -screenParametersDidChange is
// scheduled, so a location lock can stop trusting frames while macOS relocates
// windows.
- (void)locationLockDisplaysDidChange;

// Changes how input is broadcast.
- (void)setBroadcastMode:(BroadcastMode)mode;
- (void)setBroadcastingSessions:(NSArray<NSArray<PTYSession *> *> *)domains;

// Change split selection mode for all sessions in this window.
- (void)setSplitSelectionMode:(BOOL)mode excludingSession:(PTYSession *)session move:(BOOL)move;

// Use this if it might be a tmux window. The completion block will always be called eventually.
// The ready block is called after the session has started, much like the completion block in
// other session creation calls.
- (void)asyncSplitVertically:(BOOL)isVertical
                      before:(BOOL)before
                     profile:(Profile *)theBookmark
               targetSession:(PTYSession *)targetSession
                  completion:(void (^)(PTYSession *, BOOL ok))completion
                       ready:(void (^)(PTYSession *newSession, BOOL ok))ready;

// Like the above, but the new session runs `command` (nil for its profile's) with `environment`
// added to the environment it would otherwise get, and starts in `directory` if it isn't nil,
// whatever the profile's directory setting, without changing the profile. None of them applies
// to a tmux pane.
- (void)asyncSplitVertically:(BOOL)isVertical
                      before:(BOOL)before
                     profile:(Profile *)theBookmark
               targetSession:(PTYSession *)targetSession
                     command:(NSString *)command
                 environment:(NSDictionary<NSString *, NSString *> *)environment
                   directory:(NSString *)directory
                  completion:(void (^)(PTYSession *, BOOL ok))completion
                       ready:(void (^)(PTYSession *newSession, BOOL ok))ready;

// Cause every session in this window to reload its bookmark.
- (void)reloadBookmarks;

// Return all sessions in all tabs.
- (NSArray<PTYSession *> *)allSessions;

// Create a tab. Is async so it can fetch the current working directory without blocking the main
// thread.
- (void)asyncCreateTabWithProfile:(Profile *)profile
                      withCommand:(NSString *)command
                      environment:(NSDictionary *)environment
                         tabIndex:(NSNumber *)tabIndex
                   didMakeSession:(void (^)(PTYSession *session))didMakeSession
                       completion:(void (^)(PTYSession *newSession, BOOL ok))completion;

// Like the above, but the session starts in `directory` if it isn't nil, whatever the profile's
// directory setting, without changing the profile.
- (void)asyncCreateTabWithProfile:(Profile *)profile
                      withCommand:(NSString *)command
                      environment:(NSDictionary *)environment
                        directory:(NSString *)directory
                         tabIndex:(NSNumber *)tabIndex
                   didMakeSession:(void (^)(PTYSession *session))didMakeSession
                       completion:(void (^)(PTYSession *newSession, BOOL ok))completion;

- (PTYSession *)createTabWithProfile:(Profile *)profile
                         withCommand:(NSString *)command
                         environment:(NSDictionary *)environment
                            tabIndex:(NSNumber *)tabIndex
                   previousDirectory:(NSString *)previousDirectory
                              parent:(PTYSession *)parent
                          completion:(void (^)(PTYSession *, BOOL ok))completion;
- (void)addSession:(PTYSession *)session inTabAtIndex:(NSNumber *)tabIndex;
- (void)customizeCollectionBehaviorForProfile:(Profile *)profile;

// Floating panes
- (BOOL)canCreateFloatingPane;
// Whether a session iTerm2 runs itself (a shell, a command, a web page) may go into the current
// tab as a float. A tmux tab's panes belong to tmux, so it can't take one.
- (BOOL)canInstallNativeFloatingPane;
// Likewise for `tab`, which needn't be the current tab.
- (BOOL)canInstallNativeFloatingPaneInTab:(PTYTab *)tab;
+ (BOOL)canInstallNativeFloatingPaneWhenFloatsAllowed:(BOOL)canCreateFloatingPane
                                     currentTabIsTmux:(BOOL)currentTabIsTmux;
// Whether a session iTerm2 runs itself may go into the current tab as a split pane. A tmux tab's
// panes belong to tmux, so it can't take one.
- (BOOL)canInstallNativeSplitPane;
- (IBAction)newFloatingPaneWithCurrentProfile:(id)sender;
// Adds a floating pane to the current tab, starting in the current session's directory.
- (void)newFloatingPaneWithProfile:(Profile *)profile;
- (IBAction)bringFloatingPaneToFront:(id)sender;
- (IBAction)sendFloatingPaneToBack:(id)sender;
- (IBAction)toggleFloatingPanesHidden:(id)sender;
- (IBAction)dockFloatingPane:(id)sender;
- (IBAction)moveSessionToFloatingPane:(id)sender;
- (IBAction)selectNextFloatingPane:(id)sender;
- (IBAction)moveFloatingPaneUp:(id)sender;
- (IBAction)moveFloatingPaneDown:(id)sender;
- (IBAction)moveFloatingPaneLeft:(id)sender;
- (IBAction)moveFloatingPaneRight:(id)sender;
// Opens a web page in a new floating pane in the current tab.
- (void)openFloatingPaneWithURL:(NSURL *)url
                         target:(NSString *)target
                    baseProfile:(Profile *)base;
// Puts a session that has not been launched yet into the tab as a float, centered and active.
// The caller launches it.
- (void)installNewFloatingSession:(PTYSession *)newSession
                            inTab:(PTYTab *)tab
                    parentSession:(PTYSession *)parentSession;
- (PTYSession *)addFloatingPaneToTab:(PTYTab *)tab
                             profile:(Profile *)profile
                       parentSession:(PTYSession *)parentSession
                              oldCWD:(NSString *)oldCWD
                          completion:(void (^)(PTYSession *, BOOL))completion;
// As above, running `command` (nil for the profile's) with `environment` added, and starting in
// `directory` if it isn't nil.
- (PTYSession *)addFloatingPaneToTab:(PTYTab *)tab
                             profile:(Profile *)profile
                       parentSession:(PTYSession *)parentSession
                             command:(NSString *)command
                         environment:(NSDictionary<NSString *, NSString *> *)environment
                           directory:(NSString *)directory
                          completion:(void (^)(PTYSession *, BOOL))completion;

- (IBAction)duplicateSession:(id)sender;
// Duplicate Session for `session`, which is in this window. offeringHints NO skips the suggestions
// CloneHint may show after it, for a caller that has just made one itself.
- (void)duplicateSession:(PTYSession *)session offeringHints:(BOOL)offeringHints NS_SWIFT_NAME(duplicate(_:offeringHints:));
- (BOOL)canDuplicateSession:(PTYSession *)session;
- (IBAction)newTmuxWindow:(id)sender;
- (IBAction)newTmuxTab:(id)sender;
- (void)newTmuxTabAtIndex:(NSNumber *)index;
- (NSString *)tmuxPerWindowSetting;
- (void)setTmuxPerWindowSetting:(NSString *)setting
                 tmuxController:(TmuxController *)tmuxController;

// Turn full-screen mode on or off. Creates a new PseudoTerminal and moves this
// one's state into it.
- (IBAction)closeCurrentTab:(id)sender;
- (BOOL)closeTabIfConfirmed:(PTYTab *)tab;
- (BOOL)closeSessionWithConfirmation:(PTYSession *)aSession;

// Whether closing these sessions would end a workgroup on a tmux server, and so must be confirmed.
+ (BOOL)closingEndsTmuxWorkgroup:(NSArray<PTYSession *> *)sessions;

// The name a close confirmation gives `session` (the shown session's, for a stand-in).
+ (NSString *)nameForClosingSession:(PTYSession *)session;

// The attached tmux pane's session whose pane closing `session` kills, if any.
+ (PTYSession *)tmuxPaneSessionClosedByClosing:(PTYSession *)session;
- (void)closeSessionWithoutConfirmation:(PTYSession *)aSession;

// Close the named tab without confirmation. Used by the layout-
// application API and other programmatic flows.
- (void)closeTab:(PTYTab *)aTab;

- (void)changeTabColorToMenuAction:(id)sender;
- (void)moveSessionToWindow:(id)sender;

- (void)addRevivedSession:(PTYSession *)session;
// `archives` holds sessions in the arrangement that are restored from archives
// because they could not be revived. It may be nil.
- (void)addTabWithArrangement:(NSDictionary *)arrangement
                     uniqueId:(int)tabUniqueId
                     sessions:(NSArray *)sessions
                     archives:(iTermUndoCloseArchives *)archives
                 predecessors:(NSArray *)predecessors;  // NSInteger of tab uniqueId's that come before this tab.
- (void)recreateTab:(PTYTab *)tab
    withArrangement:(NSDictionary *)arrangement
           sessions:(NSArray *)sessions
           archives:(iTermUndoCloseArchives *)archives
             revive:(BOOL)revive;
// Adds a tab for each archived session.
- (void)addTabsForArchives:(iTermUndoCloseArchives *)archives;

- (IBAction)toggleToolbeltVisibility:(id)sender;

- (void)setupSession:(PTYSession *)aSession
            withSize:(NSSize *)size;

- (NSColor *)accessoryTextColorForMini:(BOOL)mini;

// Update self.screen to reflect the currently preferred screen. In practice,
// this changes self.screen to the screen with the cursor if the window is
// configured to follow it.
- (void)moveToPreferredScreen;

// Returns the preferred frame for the window if it were on a given screen.
- (NSRect)canonicalFrameForScreen:(NSScreen *)screen;
- (NSRect)canonicalFrameForScreen:(NSScreen *)screen
                      windowFrame:(NSRect)frame
                     preserveSize:(BOOL)preserveSize;

// Swap pane with another in that direction
- (void)swapPaneLeft;
- (void)swapPaneRight;
- (void)swapPaneUp;
- (void)swapPaneDown;


// Returns a restorable session that will restore the split pane, tab, or window, as needed.
- (iTermRestorableSession *)restorableSessionForSession:(PTYSession *)session;

- (void)addSessionInNewTab:(PTYSession *)object;
// `groupID` is the tab group the drop landed inside (the tab joins it), or
// nil when the tab arrived outside any group. The API passes nil and puts the
// tab in the window's order itself, so a sorted bar's drop rules don't apply.
- (void)didDonateTab:(PTYTab *)aTab
    toWindowController:(PseudoTerminal *)term
    joiningGroupWithID:(NSString *)groupID;
- (void)moveTabAtIndex:(NSInteger)selectedIndex toIndex:(NSInteger)destinationIndex;

- (PseudoTerminal *)it_moveTabToNewWindow:(PTYTab *)aTab;
- (BOOL)getAndResetRestorableState;
- (void)restoreState:(PseudoTerminalState *)state;
- (void)asyncRestoreState:(PseudoTerminalState *)state
                  timeout:(void (^)(NSArray *))timeout
               completion:(void (^)(void))completion;
- (void)ensureSaneFrame;

- (NSArray<NSString *> *)currentSnippetTags;
- (PTYTextView *)checkFirstResponder;

#pragma mark - Web

- (iTermBrowserWebView *)openTabWithURL:(NSURL *)url
                            baseProfile:(Profile *)base
                        nearSessionGuid:(NSString *)sessionGuid
                          configuration:(WKWebViewConfiguration *)configuration;

- (void)openSplitPaneWithURL:(NSURL *)url
                      target:(NSString *)target
                 baseProfile:(Profile *)base
             nearSessionGuid:(NSString *)sessionGuid
                    vertical:(BOOL)vertical;

@end

