// Implements the model class for a terminal session.

#import "Api.pbobjc.h"
#import "DVR.h"
#import "iTermAPIHelper.h"
#import "iTermEchoProbe.h"
#import "iTermEncoderAdapter.h"
#import "iTermFindDriver.h"
#import "iTermFileDescriptorClient.h"
#import "iTermActivityInfo.h"
#import "iTermMetalUnavailableReason.h"
#import "iTermWeakReference.h"
#import "ITAddressBookMgr.h"
#import "iTermPopupWindowController.h"
#import "iTermSessionNameController.h"

#import "LineBuffer.h"
#import "PTYTask.h"
#import "PTYTextView.h"
#import "PTYTextView+ARC.h"
#import "ProfileModel.h"
#import "TextViewWrapper.h"
#import "TmuxController.h"
#import "TmuxGateway.h"
#import "VT100Screen.h"
#import "VT100ScreenMark.h"
#import "WindowControllerInterface.h"
#import <AppKit/AppKit.h>
#import <Foundation/Foundation.h>
#include <sys/time.h>

NS_ASSUME_NONNULL_BEGIN

// Posted when the tmux font changes. Window layouts will need to be updated.
extern NSString *const kPTYSessionTmuxFontDidChange;

// Called when captured output for the current session changes.
extern NSString *const kPTYSessionCapturedOutputDidChange;

extern NSString *const PTYSessionCreatedNotification;
extern NSString *const PTYSessionTerminatedNotification;
extern NSString *const PTYSessionRevivedNotification;
// Posted when a session's stableID changes, as when it's restored from an arrangement.
extern NSString *const PTYSessionStableIDDidChangeNotification;
// Posted when sessions may have become findable by -[iTermController anySessionWithStableID:], as when
// a tab is added to a window, a window is registered, or a peer session is realized. The object is nil.
// userInfo[PTYSessionsMayHaveBecomeFindableSessionsKey] is an NSArray<PTYSession *> of those sessions.
extern NSString *const PTYSessionsMayHaveBecomeFindableNotification;
extern NSString *const PTYSessionsMayHaveBecomeFindableSessionsKey;
// Posted when a session's exited state changes (its process died, or Restart Session started a new one).
extern NSString *const PTYSessionExitedDidChangeNotification;
extern NSString *const iTermSessionWillTerminateNotification;
// Posted on the main thread each time the server answers a restored session’s request to
// reattach, whether or not it succeeded.
extern NSNotificationName const iTermSessionDidReattachToServerNotification;
// userInfo key of iTermSessionWillTerminateNotification: NSNumber BOOL, whether
// the session was a tmux client. -terminate clears tmuxMode before posting.
extern NSString *const iTermSessionWillTerminateWasTmuxClientKey;
extern NSString *const PTYSessionDidResizeNotification;
extern NSString *const PTYSessionDidDealloc;
extern NSNotificationName const PTYCommandDidExitNotification;
// Posted on every presentation-name change, regardless of which
// window owns the session. Unlike the older iTermNameOfSessionDidChange
// notification (which gates on the session belonging to the current
// terminal because it drives a window-scoped menu rebuild), this fires
// unconditionally so cross-window observers (e.g. the cockpit outline)
// can keep stale labels in sync. Notification object is the PTYSession.
extern NSNotificationName const PTYSessionPresentationNameDidChangeNotification;

extern NSString *const PTYCommandDidExitUserInfoKeyCommand;
extern NSString *const PTYCommandDidExitUserInfoKeyExitCode;
extern NSString *const PTYCommandDidExitUserInfoKeyRemoteHost;
extern NSString *const PTYCommandDidExitUserInfoKeyDirectory;
extern NSString *const PTYCommandDidExitUserInfoKeyDataSource;
extern NSString *const PTYCommandDidExitUserInfoKeyStartLine;
extern NSString *const PTYCommandDidExitUserInfoKeyLineCount;
// NSNumber: how many of the output's leading lines were left out of the data source. Present with the data source.
extern NSString *const PTYCommandDidExitUserInfoKeyDroppedLineCount;
extern NSString *const PTYCommandDidExitUserInfoKeyURL;
extern NSString *const PTYSessionArrangementOptionsForDuplication;
// Transient launch option (not serialized): when set, restoration starts the session in its saved
// working directory exactly once, rather than via a persistent Custom Directory profile override.
extern NSString *const PTYSessionArrangementOptionsForceOldCWD;
extern NSString *const PTYSessionArrangementOptionsUnlimitedHistory;
extern NSString *const PTYSessionArrangementOptionsArchive;
extern NSString *const PTYSessionArrangementOptionsLargeContentProvider;
// When set, restoration will not launch a replacement program if there is
// no running program to attach to; the session is finalized showing its
// restored contents. Used for code-review/diff workgroup peers so a dead
// peer leaves its last output on screen instead of spawning a stray shell.
extern NSString *const PTYSessionArrangementOptionsInhibitRelaunch;

@class CapturedOutput;
@class PSMTabRichLine;
@class iTermTabContentConfiguration;
@class iTermTabContentSnapshot;
@class iTermByteBudget;
@class iTermUpdateCadenceController;
@protocol ExternalSearchResultsController;
@class FakeWindow;
@class PTYSessionSwiftState;
@class iTermAction;
@class iTermFloatingPaneView;
@class iTermAnnouncementViewController;
@class iTermAutomaticProfileSwitcher;
@class iTermAutomaticProfileSwitchingSession;
@class iTermChannelClient;
@class iTermConductor;
@class iTermAgentConversationRecord;
@protocol iTermContentSubscriber;
@class iTermEchoProbe;
@class iTermExpect;
@class iTermImageWrapper;
@class iTermKeyBindingAction;
@class iTermNaggingController;
@class iTermPathCompletionHelper;
@class iTermRunningRemoteCommand;
@class iTermSSHReconnectionInfo;
@class iTermScriptHistoryEntry;
@class iTermSessionTabStatus;
@class iTermProgramStatusController;
@class iTermSessionModeHandler;
@class iTermStatusBarViewController;
@class iTermSwiftyStringGraph;
@class iTermVariableReference;
@class iTermVariables;
@class iTermVariableScope;
@class PTYSessionPeerPort;
@class PTYSessionZoomState;
@class PTYTab;
@class PTYTask;
@class PTYTextView;
@class PasteContext;
@class PreferencePanel;
@protocol ProcessInfoProvider;
@class PTYSession;
@class SSHIdentity;
@protocol VT100RemoteHostReading;
@class VT100Screen;
@class VT100Terminal;
@class iTermColorMap;
@class iTermCommandHistoryCommandUseMO;
@class iTermController;
@class iTermNotificationController;
@class iTermPromptOnCloseReason;
@class iTermQuickLookController;
@protocol iTermSessionScope;
@class SessionView;
@class iTermSessionNoteModel;
@class iTermSessionToolbarItem;
@class TmuxHistory;
@class WKWebViewConfiguration;

typedef NS_ENUM(NSInteger, SplitSelectionMode) {
    kSplitSelectionModeOn,
    kSplitSelectionModeOff,
    kSplitSelectionModeCancel,
    kSplitSelectionModeInspect,
    kSplitSelectionModeSelect
};

typedef enum {
    TMUX_NONE,
    TMUX_GATEWAY,  // Receiving tmux protocol messages
    TMUX_CLIENT  // Session mirrors a tmux virtual window
} PTYSessionTmuxMode;

// This is implemented by a view that contains a collection of sessions, nominally a tab.
@protocol PTYSessionDelegate<NSObject>

// Return the window controller for this session. This is the "real" one, not a
// possible proxy that gets subbed in during instant replay.
// `realParentWindow_` in PTYTab is weak and "non-nil only if parent is
// PseudoTerminal*", so callers must handle nil.
- (nullable NSWindowController<iTermWindowController> *)realParentWindow;

// A window controller which may be a proxy during instant replay.
// Backed by the same weak ref as -realParentWindow, so callers must handle nil.
- (nullable id<WindowControllerInterface>)parentWindow;

// When a surrogate view is replacing the real SessionView, a reference to the
// real (or "live") view must be held. Invoke this to add it to an array of
// live views so it will be kept alive. Use -showLiveSession:inPlaceOf: to
// remove a view from this list.
- (void)addHiddenLiveView:(SessionView *)hiddenLiveView;
- (void)session:(PTYSession *)synthetic setLiveSession:(PTYSession *)live;

// Provides a tab number for the ITERM_SESSION_ID environment variable. This
// may not correspond to the physical tab number because it's immutable for a
// given tab.
- (int)tabNumberForItermSessionId;

// Sibling sessions in this tab: tiled first, then floating.
- (NSArray<PTYSession *> *)sessions;

// Sibling sessions in the tab's tiled layout.
- (NSArray<PTYSession *> *)tiledSessions;

// Is the session a floating pane in this tab?
- (BOOL)sessionIsFloating:(PTYSession *)session;

@optional
// How many of the tab's floating panes are hidden.
- (NSInteger)sessionNumberOfHiddenFloatingPanes;

// What has happened in the hidden floats (ended, bell, new output, idle) as a small image, or nil.
- (nullable NSImage *)sessionHiddenFloatingPanesBadge;

// For a native floating pane, the largest grid that fits in its tab, as (columns, rows). Zero
// otherwise.
- (NSSize)sessionMaximumFloatingGridSize:(PTYSession *)session;

// Hides the tab's floats, or shows them again, without changing the hide toggle.
- (void)sessionSetFloatingPanesTemporarilyHidden:(BOOL)hidden;

// The floating pane holding the session, or nil if it is tiled.
- (nullable iTermFloatingPaneView *)sessionFloatingPane:(PTYSession *)session;

// Brings a floating pane to the front of the tab's floats, or sends it to the back.
- (void)sessionRaiseFloatingPane:(PTYSession *)session toFront:(BOOL)toFront;
@required

// Remove aSession from the tab.
// Remove a dead session. This should be called from [session terminate] only.
- (void)removeSession:(PTYSession *)aSession;

// Is the tab this session belongs to currently visible?
- (BOOL)sessionBelongsToVisibleTab;

// The tab number as shown in the tab bar, starting at 1. May go into double digits.
- (int)tabNumber;

- (void)updateLabelAttributes;

// End the session (calling terminate normally or killing/hiding a tmux
// session), and closes the tab if needed.
- (void)closeSession:(PTYSession *)session;
- (void)softCloseSession:(PTYSession *)session;

// Sets whether the bell indicator should show.
- (void)setBell:(BOOL)flag;

// Something changed with the profile that might cause the window to be blurred.
- (void)recheckBlur;

// Indicates if this session is the active one in its tab, even if the tab
// isn't necessarily selected.
- (BOOL)sessionIsActiveInTab:(PTYSession *)session;

// Is this session active in a currently selected tab? This ignores whether the
// window is key.
- (BOOL)sessionIsActiveInSelectedTab:(PTYSession *)session;

// Do two or more panes in this tab have different (non-nil) tab colors?
- (BOOL)sessionTabHasMultipleDistinctTabColors;

// Session-initiated name change. Nullable so implementations cope with a session
// that has no computed name yet; -[PTYTab updateTabTitleForCurrentSessionName:],
// which the implementation forwards to, is reached that way from -updateTabTitle.
- (void)nameOfSession:(PTYSession *)session didChangeTo:(nullable NSString *)newName;

// Called just before a session's font changes, while the layout still reflects the old font.
- (void)sessionWillChangeFontSize:(PTYSession *)session;

// Session-initiated font size. May cause window size to adjust.
- (void)sessionDidChangeFontSize:(PTYSession *)session
                    adjustWindow:(BOOL)adjustWindow;

// Session-initiated resize.
- (BOOL)sessionInitiatedResize:(PTYSession*)session width:(int)width height:(int)height;

// Select the "next" session in this tab.
- (void)nextSession;

// Select the "previous" session in this tab.
- (void)previousSession;

// Does the tab have a maximized pane?
- (BOOL)hasMaximizedPane;

// Lock all sessions in this tab.
- (void)lockAllSessionsInTab;

// Unlock all sessions in this tab.
- (void)unlockAllSessionsInTab;

// Are all sessions in this tab locked?
@property (nonatomic, readonly) BOOL areAllSessionsInTabLocked;

// Is any session in this tab locked?
@property (nonatomic, readonly) BOOL isAnySessionInTabLocked;

// Make session active in this tab. Assumes session belongs to thet ab.
- (void)setActiveSession:(PTYSession*)session;
- (void)setActiveSessionPreservingMaximization:(PTYSession *)session;

// Index of the tab. 0-based.
- (int)number;

// Make the containing tab selected in its window. The window may not be visible, though.
- (void)sessionSelectContainingTab;

// Add the session to the restorableSession.
- (void)addSession:(PTYSession *)self toRestorableSession:(iTermRestorableSession *)restorableSession;

// Unmaximize the maximized pane (if any) in the tab.
- (void)unmaximize;

// Tmux window number (a tmux window is like a tab).
- (void)setTmuxFontTable:(iTermFontTable *)fontTable
                hSpacing:(double)horizontalSpacing
                vSpacing:(double)verticalSpacing;

// The tmux window title changed.
- (void)sessionDidChangeTmuxWindowNameTo:(NSString *)newName;

// Returns the objectSpecifier of the tab (used to identify a tab for AppleScript).
- (NSScriptObjectSpecifier *)objectSpecifier;

// Returns the tmux window ID of the containing tab. -1 if not tmux.
- (int)tmuxWindow;

// If the tab is a tmux window, this gives its name.
- (nullable NSString *)tmuxWindowName;

- (BOOL)session:(PTYSession *)session shouldAllowDrag:(id<NSDraggingInfo>)sender;
- (BOOL)session:(PTYSession *)session performDragOperation:(id<NSDraggingInfo>)sender;

// Indicates if the splits in a tmux tab are currently being dragged. Affects how resizing works for tmux tabs.
- (BOOL)sessionBelongsToTmuxTabWhoseSplitsAreBeingDragged;

// As above but for all tabs, not just tmux.
- (BOOL)sessionBelongsToTabWhoseSplitsAreBeingDragged;

// User double clicked on title bar
- (void)sessionDoubleClickOnTitleBar:(PTYSession *)session;

// Returns the 0-based pane number to use in $ITERM_SESSION_ID.
- (NSUInteger)sessionPaneNumber:(PTYSession *)session;

// The background color changed.
- (void)sessionBackgroundColorDidChange:(PTYSession *)session;

- (void)sessionKeyLabelsDidChange:(PTYSession *)session;

- (void)sessionCurrentDirectoryDidChange:(PTYSession *)session;
- (void)sessionCurrentHostDidChange:(PTYSession *)session;
- (void)sessionProxyIconDidChange:(PTYSession *)session;
- (void)sessionDidRestart:(PTYSession *)session;

// Remove a session from the tab, even if it's the only one.
- (void)sessionRemoveSession:(PTYSession *)session;

// Returns the size of the tab in rows x cols. Initial tmux client size.
- (VT100GridSize)sessionTmuxSizeWithProfile:(Profile *)profile;

// Whether metal is allowed has changed
- (void)sessionUpdateMetalAllowed;

// The session's metal framebuffer pixel format changed (its HDR-cursor setting
// flipped), so the metal driver must be torn down and rebuilt with the new
// format. Implemented by bouncing metal for the tab.
- (void)sessionRebuildMetal;
- (void)sessionDidChangeMetalViewAlphaValue:(PTYSession *)session to:(CGFloat)newValue;

// Amount of transparency changed (perhaps to none!)
- (void)sessionTransparencyDidChange;

// Scrollback buffer cleared.
- (void)sessionDidClearScrollbackBuffer:(PTYSession *)session;

- (iTermVariables *)sessionTabVariables;
- (void)sessionDuplicateTab;

- (BOOL)sessionShouldAutoClose:(PTYSession *)session;
- (void)sessionDidChangeGraphic:(PTYSession *)session
                     shouldShow:(BOOL)shouldShow
                          image:(nullable NSImage *)image;
- (NSView *)sessionContainerView:(PTYSession *)session;


- (void)sessionDraggingEntered:(PTYSession *)session;
- (void)sessionDraggingExited:(PTYSession *)session;

- (BOOL)sessionShouldSendWindowSizeIOCTL:(PTYSession *)session;

- (void)sessionDidInvalidateStatusBar:(PTYSession *)session;
- (void)sessionAddSwiftyStringsToGraph:(iTermSwiftyStringGraph *)graph;
- (iTermVariableScope *)sessionTabScope;
- (void)sessionDidReportSelectedTmuxPane:(PTYSession *)session;
- (void)sessionDidUpdatePaneTitle:(PTYSession *)session;
- (void)sessionDidSetWindowTitle:(NSString *)title;
- (void)sessionJobDidChange:(PTYSession *)session;
- (void)sessionEditActions;
- (void)sessionEditSnippets;
- (void)session:(PTYSession *)session
setBackgroundImage:(nullable iTermImageWrapper *)image
           mode:(iTermBackgroundImageMode)imageMode
backgroundColor:(nullable NSColor *)backgroundColor;
- (nullable iTermImageWrapper *)sessionBackgroundImage;
- (iTermBackgroundImageMode)sessionBackgroundImageMode;
- (CGFloat)sessionBlend;
- (void)sessionDidUpdatePreferencesFromProfile:(PTYSession *)session;

// Signals that the session's desired toolbar items may have changed. The tab
// should run its chrome update (which calls setToolbarItems: on the view and
// refits the session if the toolbar's presence changed).
- (void)sessionDidChangeDesiredToolbarItems:(PTYSession *)session;
- (nullable id<iTermSwipeHandler>)sessionSwipeHandler;
- (BOOL)sessionIsInSelectedTab:(PTYSession *)session;
- (void)sessionDidResize:(PTYSession *)session;
- (BOOL)sessionPasswordManagerWindowIsOpen;
- (BOOL)sessionShouldDragWindowByPaneTitleBar:(PTYSession *)session;
- (void)sessionSubtitleDidChange:(PTYSession *)session;
// The evaluated rich tab content lines changed (see -tabContentLines).
- (void)sessionTabContentDidChange:(PTYSession *)session;
// The rich tab content settings of the window the session is in.
- (nullable iTermTabContentConfiguration *)sessionTabContentConfiguration;
- (void)sessionTabStatusDidChange:(PTYSession *)session;
- (void)sessionActivate:(PTYSession *)session;

- (void)session:(PTYSession *)session setFilter:(nullable NSString *)filter;
- (nullable PTYSession *)sessionSyntheticSessionFor:(PTYSession *)live;
- (void)sessionClose:(PTYSession *)session;
- (void)sessionProcessInfoProviderDidChange:(PTYSession *)session;
- (void)sessionSwapWithSessionInDirection:(int)direction;
- (BOOL)sessionBelongsToHotkeyWindow:(PTYSession *)session;
- (void)swapSession:(PTYSession *)existing withBuriedSession:(PTYSession *)buried;
- (void)session:(PTYSession *)session progressDidChange:(VT100ScreenProgress)progress;
- (void)sessionActivateSession:(PTYSession *)session
                    amongPeers:(PTYSessionPeerPort *)peerPort
                   moveToolbar:(BOOL)moveToolbar;

@end

@class SessionView;
@interface PTYSession : NSResponder <
    iTermEchoProbeDelegate,
    iTermFindDriverDelegate,
    iTermSubscribable,
    iTermTmuxControllerSession,
    iTermUniquelyIdentifiable,
    iTermWeaklyReferenceable,
    PopupDelegate,
    PTYTaskDelegate,
    PTYTextViewDelegate,
    TmuxGatewayDelegate,
    VT100ScreenDelegate>
@property(nonatomic, weak, nullable) id<PTYSessionDelegate> delegate;

// A session is active when it's in a visible tab and it needs periodic redraws (something is
// blinking, it isn't idle, etc), or when a background tab is updating its tab label. This controls
// how often -updateDisplay gets called to check for dirty characters and invalidate dirty rects,
// update the tab and window titles, stop "tail find" (searching the live session repeatedly
// because the find window is open), and evaluating partial-line triggers.
@property(nonatomic, assign) BOOL active;

// When this session last sent a newline and last had activity, as time since boot.
@property(nonatomic, readonly) iTermActivityInfo activityInfo;

@property(nonatomic, assign) BOOL alertOnNextMark;
// Prevents the pane from being dragged or detached.
@property(nonatomic, assign) BOOL locked;
// Floating session note model.
@property(nonatomic, retain, nullable) iTermSessionNoteModel *sessionNoteModel;
// This comes from prefs and is kept up to date.
@property(nonatomic, readonly) BOOL alertOnMarksinOffscreenSessions;
@property(nonatomic, copy, nullable) NSColor *tabColor;

// Seconds (monotonic) since the rendered screen contents last changed, i.e.
// since the last textViewDidFindDirtyRects. Used by the orchestrator's
// tab-status escalation backstop to tell an actively-updating session from a
// visually quiet one.
@property(nonatomic, readonly) NSTimeInterval timeSinceScreenContentsLastChanged;

// The monotonic (it_timeSinceBoot) timestamp of that last change. Compared
// for equality across checks so the backstop can tell whether the screen has
// changed since it last read it (an unchanged screen yields the same verdict,
// so there's no point re-checking).
@property(nonatomic, readonly) NSTimeInterval screenContentsLastChangedAt;

// Whether textViewDidFindDirtyRects has fired at least once. Until it has,
// the two properties above describe session creation, not an actual screen
// change, so consumers reporting "screen last changed N ago" should treat
// the age as unknown rather than implying fresh output.
@property(nonatomic, readonly) BOOL screenContentsHaveEverChanged;

@property(nonatomic, readonly, nullable) DVR *dvr;
@property(nonatomic, readonly, nullable) DVRDecoder *dvrDecoder;
// Returns the "real" session while in instant replay, else nil if not in IR.
@property(nonatomic, retain, nullable) PTYSession *liveSession;
@property(nonatomic, readonly) BOOL canInstantReplayPrev;
@property(nonatomic, readonly) BOOL canInstantReplayNext;

@property(nonatomic, readonly) BOOL isTmuxClient;
@property(nonatomic, readonly) BOOL isTmuxGateway;

// Does the session have new output? Used by -[PTYTab updateLabelAttributes] to color the tab's title
// appropriately.
@property(nonatomic, assign) BOOL newOutput;

// Do we need to prompt on close for this session?
@property(nonatomic, readonly, nullable) iTermPromptOnCloseReason *promptOnCloseReason;

// Array of subprocessess names. WARNING: This forces a synchronous update of the process cache.
// It is up-to-date but too slow to call frequently.
// The first value is the name and the second is the process title.
@property(nonatomic, readonly) NSArray<iTermTuple<NSString *, NSString *> *> *childJobNameTuples;

// Is the session idle? Used by updateLabelAttributes to send a user notification when processing ends.
@property(nonatomic, assign) BOOL havePostedIdleNotification;

// Is there new output for the purposes of user notifications? They run on a different schedule
// than tab colors.
@property(nonatomic, assign) BOOL havePostedNewOutputNotification;

@property(nonatomic, readonly) iTermSessionNameController *nameController;

// Returns the presentationName from the nameController. This is only here because
// it's nearly impossible to find all the call sites for it.
@property (nonatomic, readonly) NSString *name;

// The window title that should be used when this session is current. Otherwise defaultName
// should be used.
@property(nonatomic, copy, nullable) NSString *windowTitle;

// The path to the proxy icon that should be used when this session is current. If is nil the current directory icon
// is shown.
@property(nonatomic, retain, nullable) NSURL *preferredProxyIcon;

// Shell wraps the underlying file descriptor pair.
@property(nonatomic, retain) PTYTask *shell;

// The value of the $TERM environment var.
@property(nonatomic, copy, nullable) NSString *termVariable;

// The value of the $COLORFGBG environment var.
@property(nonatomic, copy, nullable) NSString *colorFgBgVariable;

// Screen contents, plus scrollback buffer.
@property(nonatomic, retain) VT100Screen *screen;

// The view in which this session's objects live. Can't call this from swift because of dependency madness.
// nil before -setScreenSize:parent: runs and after -terminate.
@property(nonatomic, retain, nullable) SessionView *view;
@property(nonatomic, readonly, nullable) NSView *genericView;  // Use this from swift

// Decides how often the display updates. Exposed so Swift can ask it to reconsider.
@property(nonatomic, readonly) iTermUpdateCadenceController *cadenceController;

// The view that contains all the visible text in this session and that does most input handling.
// This is the one and only subview of the document view of -scrollview.
// nil before init completes and after -terminate.
@property(nonatomic, retain, nullable) PTYTextView *textview;
@property(nonatomic, readonly, nullable) NSView *mainResponder;  // textView or browser vc depending on mode
@property(nonatomic, readonly) NSStringEncoding encoding;

// Send a character periodically.
@property(nonatomic, assign) BOOL antiIdle;

// The code to send in the anti idle timer.
@property(nonatomic, assign) char antiIdleCode;

// The interval between sending anti-idle codes.
@property(nonatomic, assign) NSTimeInterval antiIdlePeriod;

// If true, close the tab when the session ends.
@property(nonatomic, assign) iTermSessionEndAction endAction;

// Should ambiguous-width characters (e.g., Greek) be treated as double-width? Usually a bad idea.
@property(nonatomic, assign) BOOL treatAmbiguousWidthAsDoubleWidth;

// True if mouse movements are sent to the host.
@property(nonatomic, readonly) BOOL xtermMouseReporting;

// True if the mouse wheel movements are sent to the host.
@property(nonatomic, assign) BOOL xtermMouseReportingAllowMouseWheel;
@property(nonatomic, assign) BOOL xtermMouseReportingAllowClicksAndDrags;

// Profile for this session. Nil between -initSynthetic: and the first
// -setProfile: (e.g., during arrangement restore where -setView: lands
// before the profile is wired in). Use -justProfile when you want a
// guaranteed non-nil dictionary (defaults to @{}) for read-only lookups.
@property(nonatomic, copy, nullable) Profile *profile;

// Whether the profile asks to keep the Mac awake (KEY_PREVENT_SLEEP). Reading -profile from Swift
// copies the whole profile into a Swift dictionary, which is too slow for code that checks every
// session whenever any profile changes.
@property(nonatomic, readonly) BOOL preventsSleep;

// Like -profile but returns @{} instead of nil when no profile has been
// assigned yet. For Swift call sites that just want to look up keys.
@property(nonatomic, readonly) Profile *justProfile;

// The profile, typed id so Swift doesn't bridge it. Reading -profile from Swift copies every key
// into a Swift dictionary. For Swift code on hot paths that only passes the profile on to an API
// taking NSDictionary, such as iTermRightGutterPanelRegistry.
@property(nonatomic, readonly, nullable) id unbridgedProfile;

// Return the address book that the session was originally created with.
@property(nonatomic, readonly, nullable) Profile *originalProfile;

// tty device
@property(nonatomic, readonly, nullable) NSString *tty;

@property(nonatomic, assign) iTermBackgroundImageMode backgroundImageMode;

// Blend level as specified in this session's profile.
@property(nonatomic, readonly) CGFloat desiredBlend;

// Filename of background image.
@property(nonatomic, copy, nullable) NSString *backgroundImagePath;  // Used by scripting
@property(nonatomic, retain, nullable) iTermImageWrapper *backgroundImage;

@property(nonatomic, assign) float transparency;
@property(nonatomic, assign) BOOL useBoldFont;
@property(nonatomic, assign) iTermThinStrokesSetting thinStrokes;
@property(nonatomic, assign) BOOL asciiLigatures;
@property(nonatomic, assign) BOOL nonAsciiLigatures;
@property(nonatomic, assign) BOOL useItalicFont;

@property(nonatomic, readonly) BOOL logging;
@property(nonatomic, readonly) BOOL exited;

// Is bell currently in ringing state?
@property(nonatomic, assign) BOOL bell;

@property(nonatomic, readonly) int columns;
@property(nonatomic, readonly) int rows;

// Returns whether this session considers itself eligible to use the Metal renderer.
@property(nonatomic, readonly) BOOL metalAllowed;
@property(nonatomic, readonly) BOOL idleForMetal;

// Controls whether this session uses the Metal renderer.
@property(nonatomic) BOOL useMetal;

// Has this session's bookmark been divorced from the profile in the ProfileModel? Changes
// in this bookmark may happen independently of the persistent bookmark.
// You should usually not assign to this; instead use divorceAddressBookEntryFromPreferences.
@property(nonatomic, assign, readonly) BOOL isDivorced;

// Ignore resize notifications. This would be set because the session's size mustn't be changed
// due to temporary changes in the window size, as code later on may need to know the session's
// size to set the window size properly.
@property(nonatomic, assign) BOOL ignoreResizeNotifications;

// This number (int) imposes an ordering on session activity time.
@property(nonatomic, retain, nullable) NSNumber *activityCounter;

// Monotonically increasing ordinal stamped from a global counter when this
// session becomes the active session (within a tab) or its window becomes
// frontmost. 0 means it has never been active. Used for cross-window MRU
// sorting (e.g. by the Open Quickly picker).
@property(nonatomic) NSInteger lastActivityOrdinal;

// Is there a saved scroll position?
@property(nonatomic, readonly) BOOL hasSavedScrollPosition;

// Image for dragging one session.
@property(nonatomic, readonly, nullable) NSImage *dragImage;

@property(nonatomic, readonly) BOOL hasCoprocess;

@property(nonatomic, retain, nullable) TmuxController *tmuxController;

// Call this on tmux clients to get the session with the tmux gateway.
@property(nonatomic, readonly, nullable) PTYSession *tmuxGatewaySession;

@property(nonatomic, strong, nullable) id<VT100RemoteHostReading> currentHost;

@property(nonatomic, readonly) int tmuxPane;

// A tmux client session for a pane in a parked window (a workgroup peer). It has no tab;
// TmuxController keeps it in its buried registry and routes its pane's output to it. It leaves that
// state when it is adopted into a tab.
@property(nonatomic, readonly) BOOL isTmuxBuried;
// Whether the session has ever been buried, i.e. its pane has been parked: a workgroup peer.
@property(nonatomic, readonly) BOOL hasBeenTmuxBuried;
// For a session created without a tab for a parked pane.
- (void)markTmuxBuried;
// Takes a tmux client session out of its tab (whose layout no longer has its pane) and keeps it
// alive, buried, for its pane.
- (void)buryTmuxClientSession;

// FinalTerm
@property(nonatomic, readonly, nullable) NSArray *autocompleteSuggestionsForCurrentCommand;
@property(nonatomic, readonly, nullable) NSString *currentCommand;
@property(nonatomic, readonly, nullable) NSString *currentCommandUpToCursor;

// Session is not in foreground and notifications are enabled on the screen.
@property(nonatomic, readonly) BOOL shouldPostUserNotification;

@property(nonatomic, readonly) BOOL hasSelection;

@property(nonatomic, assign) BOOL highlightCursorLine;

// Used to help remember total ordering on views while one is maximized
@property(nonatomic, assign) NSPoint savedRootRelativeOrigin;

// The computed label
@property(nonatomic, readonly, nullable) NSString *badgeLabel;
@property(nonatomic, readonly, nullable) NSString *subtitle;
// Evaluated rich tab content lines, or nil when rich tab content is off.
@property(nonatomic, readonly, nullable) NSArray<PSMTabRichLine *> *tabContentLines;
// The same lines segment by segment, for combining a collapsed tab group's
// members. nil when rich tab content is off.
@property(nonatomic, readonly, nullable) iTermTabContentSnapshot *tabContentSnapshot;

// Makes rich tab content match the settings of the session's window. Call when
// they change.
- (void)updateTabContent;
@property(nonatomic, readonly, nullable) iTermSessionTabStatus *tabStatus;
// True while a status from a saved arrangement is being adopted, so the change is a
// restoration rather than news.
@property(nonatomic, readonly) BOOL tabStatusIsBeingRestored;
// The session's OSC 7501 records, or nil if the program never reported any.
// Never creates one, so views can ask about every session cheaply.
@property(nonatomic, readonly, nullable) iTermProgramStatusController *programStatusControllerIfPresent;
- (void)clearTabStatus;

// Commands issued, directories entered, and hosts connected to during this session.
// Requires shell integration.
@property(nonatomic, readonly) NSMutableArray<NSString *> *commands;  // of NSString
@property(nonatomic, readonly) NSMutableArray<NSString *> *directories;  // of NSString
@property(nonatomic, readonly) NSMutableArray<id<VT100RemoteHostReading>> *hosts;  // of VT100RemoteHost

@property (nonatomic, readonly) iTermVariables *variables;
@property (nonatomic, readonly) iTermVariableScope<iTermSessionScope> *variablesScope;
@property (nonatomic, readonly) iTermVariableScope *genericScope;  // Just like `variablesScope` but usable from Swift.

@property(atomic, readonly) PTYSessionTmuxMode tmuxMode;

// Has output been received recently?
@property(nonatomic, readonly) BOOL isProcessing;

// Browser navigation loading state
@property(nonatomic, assign) BOOL browserIsLoading;

// Indicates if you're at the shell prompt and not running a command. Returns
// NO if shell integration is not in use.
@property(nonatomic, readonly) BOOL isAtShellPrompt;

// Has it been at least a second since isProcessing became false?
@property(nonatomic, readonly) BOOL isIdle;
// When output last arrived, ignoring output caused by resizing. Seconds since the reference date.
@property(nonatomic, readonly) NSTimeInterval lastOutputTime;
// When the session was first created, carried across restorations.
@property(nonatomic, readonly) NSDate *originalCreationDate;

// The local working directory the session was last known to be in, without blocking. It keeps
// symlinks when shell integration reported it, and has them resolved when it came from the
// kernel. When none is known yet, this starts finding out and returns nil.
@property(nonatomic, readonly, nullable) NSString *currentLocalWorkingDirectory;

// Like currentLocalWorkingDirectory, but when no directory is known this waits for the lookup
// instead of returning nil.
- (void)asyncLastLocalWorkingDirectory:(void (^)(NSString * _Nullable pwd))completion;

// When the session's requested working directory did not exist at launch (for example, a restored
// session whose directory was on a drive that is no longer mounted), the launch falls back to the
// home directory and stashes the unavailable path here so a notice can be shown once the shell
// starts. Cleared after the notice is displayed. Issue 12955.
@property(nonatomic, nullable, copy) NSString *unavailableWorkingDirectory;

// The session's directory without blocking: the path variable, or else
// the last directory the session is known to have been in. When neither is
// known, this starts finding out and returns nil, and a later call returns
// what it found. Nil for a browser session.
- (nullable NSString *)knownWorkingDirectory;

// Like asyncLastLocalWorkingDirectory: but uses only a directory verified to be on this Mac, never
// a pushed path that might be remote.
- (void)asyncCurrentLocalWorkingDirectory:(void (^)(NSString * _Nullable pwd))completion;

- (void)asyncInitialDirectoryForNewSessionBasedOnCurrentDirectory:(void (^)(NSString * _Nullable pwd))completion;

// Like the above but filters by SSH identity of the new session.
// If newSessionSSHIdentity is non-nil, only returns a directory if it came from the same SSH host.
- (void)asyncInitialDirectoryForNewSessionBasedOnCurrentDirectoryWithSSHIdentity:(nullable SSHIdentity *)newSessionSSHIdentity
                                                                       completion:(void (^)(NSString * _Nullable pwd))completion;

// Like asyncInitialDirectoryForNewSessionBasedOnCurrentDirectory: but looks up the shell's (or,
// for a tmux client, the pane's) directory now instead of using a cached result, which can
// predate a recent cd.
- (void)asyncFreshInitialDirectoryForNewSession:(void (^)(NSString * _Nullable pwd))completion NS_SWIFT_NAME(asyncFreshInitialDirectoryForNewSession(_:));

// Gets the local directory as URL. Weirdly, combines the remote hostname and the local path because this is really only used for the proxy icon.
- (void)asyncGetCurrentLocationWithCompletion:(void (^)(NSURL * _Nullable url))completion;

// A UUID that uniquely identifies this session.
// Used to link serialized data back to a restored session (e.g., which session
// a command in command history belongs to). Also to link content from an
// arrangement provided to us by the OS during system window restoration with a
// session in a saved arrangement when we're opening a saved arrangement at
// startup instead of respecting the wishes of system window restoration.
// Also used by the websocket API to reference a session.
@property(nonatomic, readonly) NSString *guid;

// A stable identifier that, unlike guid, survives a shell reload
// (replaceTerminatedShellWithNewInstance rotates guid but leaves this alone) and
// is serialized into the arrangement so it also survives state restoration.
// Format "ptys_" + Crockford base32 (see iTermStableSessionID). Preferred over
// guid for binding a chat or a companion reference to a session.
@property(nonatomic, readonly) NSString *stableID;

// Indicates if this session predates a tmux split pane. Used to figure out which pane is new when
// layout changes due to a user-initiated pane split.
@property(nonatomic, assign) BOOL sessionIsSeniorToTmuxSplitPane;

@property(nonatomic, readonly) NSArray<iTermCommandHistoryCommandUseMO *> *commandUses;
@property(nonatomic, readonly) BOOL eligibleForAutoCommandHistory;

// If we want to show quicklook this will not be nil.
@property(nonatomic, readonly, nullable) iTermQuickLookController *quickLookController;

@property(nonatomic, readonly) NSDictionary<NSString *, NSString *> *keyLabels;
@property(nonatomic, readonly) iTermRestorableSession *restorableSession;
@property(nonatomic) BOOL copyMode;

// Is the user currently typing at a password prompt?
@property(nonatomic, readonly) BOOL passwordInput;

// Records whether the user is typing at a password prompt. A change redraws the cursor, which is
// drawn as a key at a password prompt, updates secure keyboard entry and, on entering a prompt,
// may offer the password manager or Touch ID for sudo.
- (void)updatePasswordInput:(BOOL)passwordInput;

@property(nonatomic) BOOL isSingleUseSession;
@property(nonatomic) BOOL overrideGlobalDisableMetalWhenIdleSetting;
@property(nonatomic, readonly) BOOL canProduceMetalFramecap;
@property(nonatomic, readonly, nullable) NSColor *textColorForStatusBar;
// May be nil before the colormap has been populated (e.g., during early
// init, before -setPreferencesFromAddressBookEntry: runs).
@property(nonatomic, readonly, nullable) NSColor *processedBackgroundColor;
@property(nonatomic, readonly, nullable) NSImage *tabGraphic;
@property(nonatomic, readonly, nullable) iTermStatusBarViewController *statusBarViewController;
@property(nonatomic, readonly) BOOL shouldShowTabGraphic;
@property(nonatomic, readonly, nullable) NSData *backspaceData;
@property(nonatomic, readonly) iTermEchoProbe *echoProbe;
@property(nonatomic, readonly) BOOL canOpenPasswordManager;
@property(nonatomic) BOOL shortLivedSingleUse;
@property(nonatomic) BOOL needsNewTerminalKeyboardForced;

// nil unless this session has an active workgroup instance.
@property(nonatomic, readonly, nullable) NSArray<iTermSessionToolbarItem *> *desiredToolbarItems;
@property(nonatomic, retain, nullable) NSMutableDictionary<NSString *, NSString *> *hostnameToShell;  // example.com -> fish
@property(nonatomic, readonly) NSString *sessionId;
@property(nonatomic, retain, nullable) NSNumber *cursorTypeOverride;
@property(nonatomic, readonly, nullable) NSDictionary *environment;
@property(nonatomic, readonly) BOOL hasNontrivialJob;
@property(nonatomic, readonly) BOOL tmuxPaused;
@property(nonatomic, readonly, nullable) NSString *userShell;  // Something like "/bin/bash".
@property(nonatomic, copy, nullable) NSString *filter;
@property(nonatomic, readonly, strong, nullable) iTermAsyncFilter *asyncFilter;
@property(nonatomic, readonly, nullable) NSMutableArray<id<iTermContentSubscriber>> *contentSubscribers;
@property(nonatomic, readonly, nullable) PTYSessionZoomState *stateToSaveForZoom;  // current state to restore after exiting zoom in the future
@property(nonatomic, strong, nullable) PTYSessionZoomState *savedStateForZoom;  // set in synthetic sessions, not in live sessions.
@property(nonatomic) BOOL inScreenshotMode;  // set for synthetic sessions used for screenshot capture
// Set on the synthetic session when entering instant replay: the window frame from
// before replay. Instant replay shrinks the window because the synthetic session drops
// the live session's chrome (peer-mode toolbar, gutter panels); this lets the exit
// restore the window exactly instead of leaving it short. nil for non-replay synthetics.
@property(nonatomic, strong, nullable) NSValue *savedWindowFrameForInstantReplay;

// Excludes SESSION_ARRANGEMENT_CONTENTS. Nil if session not created from arrangement.
@property(nonatomic, copy, nullable) NSDictionary *foundingArrangement;
@property(nonatomic, readonly, nullable) id<ExternalSearchResultsController> externalSearchResultsController;
@property(nonatomic, readonly, nullable) SSHIdentity *sshIdentity;
@property(nonatomic, readonly, nullable) NSArray<iTermSSHReconnectionInfo *> *sshCommandLineSequence;
// The ssh hops to replay when the program about to be launched connects through SSH Integration:
// the first gives its directory, the rest are jumped to from there. See Duplicate Session.
- (void)setPendingJumpsForNextLaunch:(NSArray<iTermSSHReconnectionInfo *> *)jumps;
@property(nonatomic, readonly, nullable) id<ProcessInfoProvider> processInfoProvider;
@property(nonatomic, readonly) BOOL shouldShowAutoComposer;
@property(nonatomic, readonly) NSString *regularExpressonForNonLowPrecisionSmartSelectionRulesCombined;
@property(nonatomic, strong, nullable) NSCursor *defaultPointer;
@property(nonatomic, readonly, nullable) iTermConductor *conductor;
// An ssh integration connection that was nested is being recovered depth by depth.
@property(nonatomic, readonly) BOOL isRecoveringNestedSSHConnection;
// The conductor for the host this session's shell runs on: its own, or for a tmux pane, the
// gateway's, since a pane never owns one. nil for a session on this Mac.
@property(nonatomic, readonly, nullable) iTermConductor *hostConductor;
// The AI coding agent conversation last reported running here, kept in restorable state so a
// restart that ends the agent can offer to resume it. Set through
// iTermAgentConversationResumeOffers, which also withdraws a stale offer.
@property(nonatomic, strong, nullable) iTermAgentConversationRecord *agentConversation;

// A framer pane (a workgroup peer running as a pane of its leader's framer) started running
// `command` (its launch command, which a restart reuses) as `pid` on the leader's host. A pane
// adopted after it was stranded has no launch command.
- (void)framerPaneDidStartWithCommand:(nullable NSString *)command remotePID:(pid_t)pid;
// The terminal identity variables a framer pane's program gets on the remote host.
- (NSDictionary<NSString *, NSString *> *)framerPaneEnvironment;
@property(nonatomic, readonly) iTermExpect *expect;
@property(nonatomic, strong) iTermRunningRemoteCommand *runningRemoteCommand;
@property(nonatomic, readonly) iTermSessionModeHandler *modeHandler;
@property(nonatomic, strong, nullable) iTermPathCompletionHelper *pathCompletionHelper;
@property(nonatomic, readonly) NSMutableArray<iTermChannelClient *> *channelClients;
@property(nonatomic, copy, nullable) NSString *channelUID;
@property(nonatomic, copy, nullable) NSString *channelParentGuid;

// Autodetected dominant color, otherwise configured bg color
@property(nonatomic, readonly, nullable) NSColor *effectiveUnprocessedBackgroundColor;
@property(nonatomic, readonly, nullable) NSColor *effectiveProcessedBackgroundColor;

// For browser sessions: the page's background color (from the web view's
// underPageBackgroundColor). When set, it overrides the profile background color
// for the minimal theme's light/dark decision and tab tint. Setting it is rate
// limited internally because propagation triggers a relayout.
@property(nonatomic, strong, nullable) NSColor *browserBackgroundColor;

// Keeps a browser session's web view from inheriting the Minimal theme's
// page-derived appearance (see iTermBrowserWebViewAppearance).
- (void)updateBrowserWebViewAppearance;

// The page background color to use for the minimal-theme browser tint, or nil to use
// the profile color. Non-nil only for a browser session that has reported a page color
// while the minimal tab style is active. Single source of the minimal-browser tint
// decision shared by effectiveUnprocessedBackgroundColor, colorMapShouldBeInDarkMode,
// and minimalThemeTextColor.
@property(nonatomic, readonly, nullable) NSColor *minimalBrowserTintColor;
@property(nonatomic, readonly) BOOL abortBury;
@property(nonatomic, readonly) BOOL isArchive;
@property(nonatomic, copy, nullable) NSString *browserTarget;

@property(nonatomic, retain) iTermAutomaticProfileSwitcher *automaticProfileSwitcher;
@property(nonatomic, readonly, nullable) iTermAutomaticProfileSwitchingSession *apsContext;

@property(nonatomic, readonly, retain) iTermNaggingController *naggingController;
@property(nonatomic, readonly, strong) PTYSessionSwiftState *swiftState;

#pragma mark - methods

// Decide IT2_APP_PATH for a new job's environment, in place.
//
// The variable names the iTerm2 that the it2 CLI asks for a cookie by AppleScript, which
// only matters when several builds share a bundle identifier. Exposed as a class method so
// the rule can be tested without building a session; see SessionIT2AppPathTests.
+ (void)applyIT2AppPathTo:(NSMutableDictionary *)env
                suiteName:(nullable NSString *)suiteName
           settingEnabled:(BOOL)settingEnabled
               bundlePath:(NSString *)bundlePath;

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

// Variables persisted into a saved arrangement, excluding the AI tab title (which
// is re-derived on restore, so persisting it is dead data and would leak a model
// summary of the screen into the plist). Exposed for testing.
- (NSDictionary *)encodableArrangementVariables;

// Whether the auto-composer drop-down is visible and active - i.e. the running command
// is captured in the prompt-mark history (recentCommands.last) rather than only recorded
// at command end. Used by the AI-title context to decide the running-command dedup.
- (BOOL)haveAutoComposer;

+ (BOOL)handleShortcutWithoutTerminal:(NSEvent*)event;

// Considers offering to enable physical-key key-binding matching for a keyDown that
// no binding claimed. Call once per keyDown from the app's key-event router. `session`
// is the terminal session receiving the keystroke, or nil when a non-terminal
// responder/window is focused (in which case a modal is used instead of a banner).
+ (void)maybeSuggestPhysicalKeyBindingsForKeyDownEvent:(NSEvent *)event
                                             inSession:(nullable PTYSession *)session;
+ (void)selectMenuItem:(NSString*)theName;
+ (void)registerBuiltInFunctions;
+ (NSMapTable<NSString *, PTYSession *> *)sessionMap;

// The it2 authorization announcement identifier, keyed on the conductor's guid so
// distinct conductors (even sharing an ssh display name) get distinct announcements and
// cannot cross-cancel each other's prompt. Exposed for testing.
+ (NSString *)it2AuthorizationAnnouncementIdentifierForGUID:(NSString *)guid;

#if DEBUG
// Presses button `index` of the it2 authorization announcement for conductor `guid`, exactly as a
// click would. Development builds only, for the ssh integration live harness, which has no other
// way to answer the prompt. Returns NO when no such announcement is pending.
- (BOOL)debugAnswerIT2AuthorizationForConductorGUID:(NSString *)guid selection:(int)index;
// Presses button `index` of the announcement with `identifier`, as a click would. Returns NO when
// there is none. For harnesses.
- (BOOL)debugSelectAction:(int)index ofAnnouncementWithIdentifier:(NSString *)identifier;
#endif

// Register the contents in the arrangement so that if the session is later
// restored from an arrangement with the same guid as |arrangement|, the
// contents will be copied over.
+ (void)registerSessionInArrangement:(NSDictionary *)arrangement;

// Forget all sessions registered with registerSessionInArrangement. Normally
// called after startup activities are done.
+ (void)removeAllRegisteredSessions;

- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initSynthetic:(BOOL)synthetic NS_DESIGNATED_INITIALIZER;

- (void)didFinishInitialization;

// Jump to a particular point in time.
- (long long)irSeekToAtLeast:(long long)timestamp;

// Begin showing DVR frames from some live session.
- (void)setDvr:(nullable DVR*)dvr liveSession:(nullable PTYSession*)liveSession;
- (void)clearInstantReplay;

- (void)willRetireSyntheticSession:(PTYSession *)syntheticSession;

// Append a bunch of lines from this (presumably synthetic) session from another (presumably live)
// session.
- (void)appendLinesInRange:(NSRange)rangeOfLines fromSession:(PTYSession *)source;

// Go forward/back in time. Must call setDvr:liveSession: first.
- (void)irAdvance:(int)dir;

// Session specific methods
- (BOOL)setScreenSize:(NSSize)size parent:(nullable id<WindowControllerInterface>)parent;

// triggers
- (void)setAllTriggersEnabled:(BOOL)enabled;
- (BOOL)anyTriggerCanBeEnabled;
- (BOOL)anyTriggerCanBeDisabled;
// (regex, enabled)
- (NSArray<iTermTuple<NSString *, NSNumber *> *> *)triggerTuples;
- (void)toggleTriggerEnabledAtIndex:(NSInteger)index;

+ (void)drawArrangementPreview:(NSDictionary *)arrangement frame:(NSRect)frame dark:(BOOL)dark;
- (void)setSizeFromArrangement:(NSDictionary*)arrangement;
+ (nullable PTYSession*)sessionFromArrangement:(NSDictionary *)arrangement
                                         named:(nullable NSString *)arrangementName
                                        inView:(SessionView *)sessionView
                                  withDelegate:(nullable id<PTYSessionDelegate>)delegate
                                 forObjectType:(iTermObjectType)objectType
                            partialAttachments:(nullable NSDictionary *)partialAttachments
                                       options:(nullable NSDictionary *)options;
+ (BOOL)arrangementHasSavedProgramData:(NSDictionary *)arrangement;

- (nullable PTYSession *)newSessionForChannelID:(NSString *)channelID command:(NSString *)command;

// tmuxController is nil when PTYTab only resizes views for a new layout; the
// arrangement then has no font or key mapping overrides.
+ (NSDictionary *)arrangementFromTmuxParsedLayout:(NSDictionary *)parseNode
                                         bookmark:(Profile *)bookmark
                                   tmuxController:(nullable TmuxController *)tmuxController
                                           window:(int)window;
+ (NSDictionary *)arrangementForChannelID:(NSString *)channelID
                                  profile:(Profile *)profile
                         workingDirectory:(NSString *)workingDirectory
                                     size:(VT100GridSize)size;
+ (nullable NSString *)guidInArrangement:(NSDictionary *)arrangement;
// The grid a session had when its arrangement was saved, or 0x0 if it doesn't say.
+ (VT100GridSize)gridSizeInArrangement:(NSDictionary *)arrangement;
// Returns a copy of the arrangement of a session archived at `path` that is
// restored as an archive even when no archive option is given. A tab
// arrangement containing it can be restored without a live session for it.
+ (NSDictionary *)arrangement:(NSDictionary *)arrangement markedAsArchiveAtPath:(NSString *)path;
+ (BOOL)arrangementIsMarkedAsArchive:(NSDictionary *)arrangement;

// The canonicalized stableID stored in an arrangement, or nil if the
// arrangement predates the stableID (or carries a malformed one).
+ (nullable NSString *)stableIDInArrangement:(NSDictionary *)arrangement;
+ (nullable NSString *)initialWorkingDirectoryFromArrangement:(NSDictionary *)arrangement;

- (void)textViewFontDidChange;

- (void)notifyActive;

// Set rows, columns from arrangement.
- (void)resizeFromArrangement:(NSDictionary *)arrangement;

- (void)startProgram:(NSString *)program
                 ssh:(BOOL)ssh
             browser:(BOOL)browser
         environment:(nullable NSDictionary *)prog_env
         customShell:(nullable NSString *)customShell
              isUTF8:(BOOL)isUTF8
       substitutions:(nullable NSDictionary *)substitutions
         arrangement:(nullable NSString *)arrangement
     fromArrangement:(BOOL)fromArrangement
webViewConfiguration:(nullable WKWebViewConfiguration *)webViewConfiguration
          completion:(nullable void (^)(BOOL))completion;

// This is an alternative to runCommandWithOldCwd and startProgram. It attaches
// to an existing server. Use only if [iTermAdvancedSettingsModel runJobsInServers]
// is YES.
- (void)attachToServer:(iTermGeneralServerConnection)serverConnection
            completion:(nullable void (^)(void))completion;

// Acts like the user pressing cmd-W but without confirmation.
- (void)close;

- (void)softTerminate;
- (void)terminate;

// Tries to revive a terminated session. Returns YES on success. It should be re-added to a tab if
// after reviving.
- (BOOL)revive;

// Make a terminated session stop being revivable now rather than when its
// undo window runs out.
- (void)hardStop;

// Pause/resume the countdown that makes a terminated-but-restorable session stop
// being restorable, so a modal alert can be shown without the session expiring.
// The remaining time is preserved across the pause.
- (void)pauseTerminationTimer;
- (void)resumeTerminationTimer;

// Preferences
- (void)setPreferencesFromAddressBookEntry: (NSDictionary *)aePrefs;
- (void)loadInitialColorTableAndResetCursorGuide;

// Call this after the profile changed. If not divorced, the profile and
// settings are updated. If divorced, changes are found in the session and
// shared profiles and merged, updating this object's addressBookEntry and
// overriddenFields.
- (BOOL)reloadProfile;

- (void)inheritDivorceFrom:(PTYSession *)parent decree:(NSString *)decree;

- (BOOL)shouldSendEscPrefixForModifier:(unsigned int)modmask;

// Writes output as though a key was pressed. Broadcast allowed. Supports tmux integration properly.
- (void)writeTask:(NSString *)string;
- (void)enterUsername:(NSString *)username;

// Writes output as though a key was pressed. Does not broadcast. Supports tmux integration properly.
- (void)writeTaskNoBroadcast:(NSString *)string;

// Write with a particular encoding. If the encoding is just session.terminal.encoding then pass
// NO for `forceEncoding` and the terminal's encoding will be used instead of `optionalEncoding`.
- (void)writeTaskNoBroadcast:(NSString *)string
                    encoding:(NSStringEncoding)optionalEncoding
               forceEncoding:(BOOL)forceEncoding
                   reporting:(BOOL)reporting;

- (void)writeLatin1EncodedData:(NSData *)data broadcastAllowed:(BOOL)broadcast reporting:(BOOL)reporting;

// Inject a synthesized key event into the session as if the user typed it at the
// keyboard. Runs it through the SAME path a physical key takes - the accept/gating
// check (keystroke monitors, copy mode, tmux unpause), profile key bindings (e.g.
// Delete sends ^H), the browser guard, and the session's key mapper - so behavior
// matches a real press, then (for a discrete tap) delivers the matching key-up when
// the program wants key-ups. Broadcast to split panes is suppressed. Used by the
// companion app's on-screen keyboard.
//
// If literalText is non-nil/non-empty, the character has no single-keystroke mapping
// on the mac's layout (accented letter, emoji, dead-key result) and its synthesized
// key code would be mis-encoded by the CSI-u mapper; the text is then written
// literally instead of mapped, but still behind the same accept-gate and broadcast
// suppression.
- (void)injectSynthesizedKeyEvent:(NSEvent *)event literalText:(nullable NSString *)literalText
    NS_SWIFT_NAME(injectSynthesizedKeyEvent(_:literalText:));

// Records that the user just sent input to this session. Broadcastable writes
// call this themselves; call it explicitly only for a user-initiated write that
// deliberately does not broadcast, such as password entry. Drives the cursor
// movement animation gate.
- (void)noteUserInput;

// Inject a mouse scroll-wheel report into the session as if the user
// scrolled the wheel `lines` notches over the middle of the screen.
// up=YES scrolls toward older content (MOUSE_BUTTON_SCROLLUP), up=NO
// toward newer content. Returns NO without writing anything when the
// foreground program hasn't enabled mouse reporting
// (terminalMouseMode == MOUSE_REPORTING_NONE): there is no scroll
// sequence to send in that case. Used by the orchestrator's
// scroll_wheel tool to page through a full-screen app's own scrollback
// when it's on the (soft) alternate screen.
- (BOOL)reportScrollWheelForOrchestratorUp:(BOOL)up lines:(NSInteger)lines
    NS_SWIFT_NAME(reportScrollWheelForOrchestrator(up:lines:));

// YES when a scroll-wheel report would actually be sent for this session,
// matching the full gate the live wheel path uses
// (PTYMouseHandler.terminalWantsMouseReports plus its wheel sub-gate):
// the profile's mouse-reporting setting (xtermMouseReporting, including
// its restrict-to-alternate-screen rule) AND the "report mouse wheel
// events" sub-setting (xtermMouseReportingAllowMouseWheel) AND a mouse
// mode that reports the wheel (normal / button-motion / any-motion;
// highlight-tracking mode reports selection clicks but never scroll, so
// it's excluded). This is the single source of truth for "scroll
// reporting is possible": both reportScrollWheelForOrchestratorUp:lines:
// and the mouse_reporting hint the orchestrator surfaces to the agent
// read it, so the advertised capability and the actual behavior can't
// drift apart, and we never inject scroll bytes the user opted out of.
// Exposed so Swift callers can gate the scroll_wheel tool without
// referencing the C MouseMode enum directly.
@property (nonatomic, readonly) BOOL scrollWheelReportingEnabled;

- (void)updateViewBackgroundImage;
- (void)invalidateBlend;
- (void)setShowAlternateScreen:(BOOL)showAlternateScreen announce:(BOOL)announce;

// PTYTextView
- (BOOL)hasTextSendingKeyMappingForEvent:(NSEvent*)event;
- (BOOL)willHandleEvent: (NSEvent *)theEvent;
- (void)handleEvent: (NSEvent *)theEvent;
- (void)insertNewline:(nullable id)sender;
- (void)insertTab:(nullable id)sender;
- (void)moveUp:(nullable id)sender;
- (void)moveDown:(nullable id)sender;
- (void)moveLeft:(nullable id)sender;
- (void)moveRight:(nullable id)sender;
- (void)pageUp:(nullable id)sender;
- (void)pageDown:(nullable id)sender;
- (void)paste:(nullable id)sender;
- (void)pasteString:(NSString *)str flags:(PTYSessionPasteFlags)flags;
// Paste `string` literally (no bracketing, no warnings), waiting `delay` seconds
// after any in-progress paste drains before writing it. Used to submit a
// preceding bracketed paste with a Return without the Return being absorbed into
// the paste. See -[iTermPasteHelper pasteLiteralString:afterDelay:].
- (void)pasteLiteralString:(NSString *)string afterDelay:(NSTimeInterval)delay;
- (void)deleteBackward:(nullable id)sender;
- (void)deleteForward:(nullable id)sender;
- (void)setSplitSelectionMode:(SplitSelectionMode)mode move:(BOOL)move;
- (void)setSmartCursorColor:(BOOL)value;

// Returns the frame size for a scrollview that perfectly contains the contents
// of this session based on rows/cols, and taking into account the presence of
// a scrollbar.
- (NSSize)idealScrollViewSizeWithStyle:(NSScrollerStyle)scrollerStyle;
- (void)lockScroll;

// Update the scrollbar's visibility and style. Returns YES if a change was made.
// This is the one and only way that scrollbars should be changed after initialization. It ensures
// the content view's frame is updated.
- (BOOL)setScrollBarVisible:(BOOL)visible style:(NSScrollerStyle)style;

// Change the size of the session and its tty.
- (void)setSize:(VT100GridSize)size;

// Gives the session's floating pane, if it has one, the outline color for when it is active: the
// border around the active pane if the profile asks for one.
- (void)updateFloatingPaneOutlineColor;

// Resize the grid the way a terminal-initiated resize does, honoring the same
// window-fitting logic. Note the unusual argument convention: proposedSize.width
// is the desired row count and proposedSize.height is the desired column count
// (a value of -1 means "keep the current dimension" and 0 means "as many as the
// window allows").
- (void)reallySetCellSize:(VT100GridSize)proposedSize;

// Whether a terminal/content-initiated resize (reallySetCellSize:) would actually
// take effect right now: YES only for a freely-resizable, non-fullscreen window
// whose width is not locked. NO for maximized, edge-attached (fixed by percentage
// or cells), and full-screen windows.
- (BOOL)companionSessionCanResizeWindow;

// Returns the number of pixels over or under the an ideal size.
// Will never exceed +/- cell size/2.
// If vertically is true, proposedSize is a height, else it's a width.
// Example: If the line height is 10 (no margin) and you give a proposed size of 101,
// 1 is returned. If you give a proposed size of 99, -1 is returned.
- (int)overUnder:(int)proposedSize inVerticalDimension:(BOOL)vertically;

- (void)pushWindowTitle;
- (void)popWindowTitle;
- (void)pushIconTitle;
- (void)popIconTitle;
- (void)setUntrustedIconName:(nullable NSString *)theName;

- (void)clearBuffer;
- (void)clearScrollbackBuffer;
- (void)logStart;
// Starts logging to the file at path without asking where.
- (void)startLoggingAt:(NSString *)path append:(BOOL)shouldAppend style:(iTermLoggingStyle)style;
- (void)logStop;

// Display timer stuff
- (void)updateDisplayBecause:(NSString *)reason;
- (void)doAntiIdle;
- (nullable NSString*)ansiColorsMatchingForeground:(nullable NSDictionary*)fg andBackground:(nullable NSDictionary*)bg inBookmark:(Profile*)aDict;

- (void)changeFontSizeDirection:(int)dir;
- (void)setFontTable:(iTermFontTable *)fontTable
   horizontalSpacing:(CGFloat)horizontalSpacing
     verticalSpacing:(CGFloat)verticalSpacing;

// Assigns a new GUID to the session so that changes to the bookmark will not
// affect it. Returns the GUID of a divorced bookmark. Does nothing if already
// divorced, but still returns the divorced GUID.
- (NSString*)divorceAddressBookEntryFromPreferences;
- (void)remarry;

// After divorcing, if there are already profile values that differ from underlying, call this to
// set overridden fields.
- (void)refreshOverriddenFields;

// Call refresh on the textview and schedule a timer if anything is blinking.
- (void)refresh;
// The cheap job refresh an inactive session gets on each display update: applies the process
// cache's answer for this session's job if it has one, and leaves the job alone if it does not.
- (void)refreshForegroundJobFromCacheIfAvailable;

// Force a jiggle (re-layout) of the session view so triggers have a chance to fire.
- (void)setNeedsJiggle:(BOOL)needsJiggle;

// Open the current selection with semantic history.
- (void)openSelection;

// Jump to the saved scroll position
- (void)jumpToSavedScrollPosition;

// Search for the selected text.
- (void)findWithSelection;

// Show the find view
- (void)userInitiatedShowFindPanel;
- (void)showFindPanel;
- (void)showFilter;
- (void)stopFiltering;
// For a filter's stand-in being retired without going back to its live session: stops filtering
// the live session's content, with none of -stopFiltering's effects on the tab or focus.
- (void)stopFilteringLiveSessionQuietly;
// Whether a process name (as the process cache reports it, maybe "-zsh") is an interactive shell.
+ (BOOL)processNameIsAShell:(nullable NSString *)name;

// Find next/previous occurrence of find string.
- (void)searchNext;
- (void)searchPrevious;
- (void)convertVisibleSearchResultsToContentNavigationShortcutsWithAction:(iTermContentNavigationAction)action
                                                               clearOnEnd:(BOOL)clearOnEnd;

- (void)setPasteboard:(nullable NSString *)pbName;
- (void)stopCoprocess;
- (void)launchSilentCoprocessWithCommand:(NSString *)command;

- (void)setFocused:(BOOL)focused;
- (void)performBlockWithoutFocusReporting:(void (^NS_NOESCAPE)(void))block;
- (void)incrementDisableFocusReporting:(NSInteger)delta;
- (BOOL)wantsContentChangedNotification;

// The dcsID identifies the parser associated with this session. Parsers run in
// a different thread and communication between the main thread and the parser
// thread use the dcsID to ensure that the current parser is still the one that
// the main thread is expecting.
- (void)startTmuxMode:(NSString *)dcsID;

- (void)tmuxDetach;
// Returns YES if this session is a browser session.
- (BOOL)isBrowserSession;
// Two sessions are compatible if they may share the same tab. Tmux clients
// impose this restriction because they must belong to the same controller.
- (BOOL)isCompatibleWith:(PTYSession *)otherSession;
- (void)setTmuxPane:(int)windowPane;
- (void)setTmuxHistory:(nullable TmuxHistory *)history
            altHistory:(nullable TmuxHistory *)altHistory
                 state:(NSDictionary *)state;
- (void)toggleTmuxPausePane;

- (void)addNoteAtCursor;
- (void)addNoteToSelection;
- (void)previousMark;
- (void)nextMark;
- (void)previousAnnotation;
- (void)nextAnnotation;
- (void)scrollToMark:(id<iTermMark>)mark;
- (void)scrollToNamedMark:(id<iTermGenericNamedMarkReading>)mark;
- (void)scrollToMarkWithGUID:(NSString *)guid;
- (void)revealPromptMarkWithID:(NSString *)guid;
- (void)saveScrollPositionWithName:(nullable NSString *)name;
- (void)renameMark:(id<iTermGenericNamedMarkReading>)mark to:(nullable NSString *)newName;
- (nullable NSArray<id<iTermGenericNamedMarkReading>> *)namedMarks;
- (void)removeNamedMark:(id<iTermGenericNamedMarkReading>)mark;
- (BOOL)canAddNamedMark;

// Select this session and tab and bring window to foreground.
- (void)reveal;
// Switch the workgroup peer switcher to this session within its shared pane,
// if needed, without ordering the window front, activating the app, or
// changing the selected tab. See the implementation for details.
- (void)revealAsPeerWithoutActivatingWindow;
- (void)revealSelection:(iTermSelection *)selection;
- (void)highlightMarkOrNote:(nullable id<IntervalTreeImmutableObject>)obj;

// Make this session active in its tab but don't reveal the tab or window if not already active.
- (void)makeActive;

// Refreshes the textview and takes a snapshot of the SessionView.
- (nullable NSImage *)snapshot;
- (nullable NSImage *)snapshotCenteredOn:(VT100GridAbsCoord)coord size:(NSSize)size;

// Renders just the currently-visible terminal grid (no chrome) via the offscreen
// drawing helper. Works whether or not Metal is the active renderer. Falls back
// to a Metal capture or the SessionView snapshot if the offscreen render isn't
// possible (e.g. empty visible range, zero-width textview frame, missing data
// source), so the returned image may include chrome or be empty in those cases.
- (nullable NSImage *)terminalContentSnapshot;

// Renders one slice of the session's configured background (a background image
// with its mode and default-background blend, or the solid background color when
// there's no image) for compositing behind a screenshot whose content has
// transparent margins and uncovered areas. The background is laid out as though
// the pane were `totalSize`; `sliceRect` (in that full space, origin bottom-left)
// selects the region to render, so callers can render large screenshots in bounded
// pieces. Must be called on the main thread. The result is opaque.
- (nullable NSImage *)screenshotBackgroundSliceForRect:(NSRect)sliceRect
                                           ofTotalSize:(NSSize)totalSize;

// Renders the visible screen contents to PNG data for the scripting API. The
// session’s own background fill is applied by the shared snapshot path.
- (nullable NSData *)screenshotPNGData;

- (void)enterPassword:(NSString *)password;

- (void)queueAnnouncement:(iTermAnnouncementViewController *)announcement
               identifier:(NSString *)identifier;

- (void)tryToRunShellIntegrationInstallerWithPromptCheck:(BOOL)promptCheck;

- (BOOL)encodeArrangementWithContents:(BOOL)includeContents
                              encoder:(id<iTermEncoderAdapter>)encoder;

- (BOOL)encodeArrangementWithContents:(BOOL)includeContents
                              encoder:(id<iTermEncoderAdapter>)result
                   replacementProfile:(nullable Profile *)replacementProfile
                          saveProgram:(BOOL)saveProgram
                         pendingJumps:(nullable NSArray<iTermSSHReconnectionInfo *> *)pendingJumps
                              options:(nullable NSDictionary *)options;

- (BOOL)canChangeProfileInArrangement;
- (void)changeProfileInArrangement;

- (void)toggleTmuxZoom;
- (void)forceTmuxDetach;
- (void)tmuxDidDisconnect;
// The end action -tmuxDidDisconnect follows.
@property(nonatomic, readonly) iTermSessionEndAction endActionWhenTmuxDetaches;
- (void)tmuxWindowTitleDidChange;

- (void)restoreStateForZoom:(nullable PTYSessionZoomState *)state;

// This is to work around a macOS bug where setNeedsDisplay: on the root view controller does not
// cause the TextViewWrapper to be redrawn in its entirety.
- (void)setNeedsDisplay:(BOOL)needsDisplay;

// Kill the running command (if possible), print a banner, and rerun the profile's command.
- (void)restartSession;

// Like restartSession, but replace the program before relaunching. Used by
// workgroups so a "reload" button or a per-file diff selector can restart
// the session with a different command instead of just typing keystrokes
// into whatever's running.
- (void)restartSessionWithCommand:(nullable NSString *)command;

// Make this session's textview the first responder.
- (void)takeFocus;

- (nullable id)tmuxFormat:(NSString *)tmuxFormat
                reference:(iTermVariableReference *)ref
                    error:(out NSError * _Nullable * _Nullable)errorPtr;

// Show an announcement explaining why a restored session is an orphan.
- (void)showOrphanAnnouncement;
// Whether an ssh client runs in this session's job.
- (BOOL)jobHasSSHClient;

- (BOOL)hasAnnouncementWithIdentifier:(NSString *)identifier;

// Change the current profile but keep the name the same.
- (BOOL)setProfile:(NSDictionary *)newProfile
    preservingName:(BOOL)preserveName;

// Make the scroll view's document view be this session's textViewWrapper.
- (void)setScrollViewDocumentView;

// Set a value in the session's dictionary without affecting the backing profile.
- (void)setSessionSpecificProfileValues:(NSDictionary *)newValues;
- (void)setSessionSpecificProfileValues:(NSDictionary *)newValues reload:(BOOL)reload;
// preserveColorBaselines:YES leaves _preEscapeSequenceColors intact for the keys
// being written. Used by binding observers so applying a bound (i:N) color does
// not clear the Edit-Session baseline a later reset restores.
- (void)setSessionSpecificProfileValues:(NSDictionary *)newValues
                                 reload:(BOOL)reload
                  preserveColorBaselines:(BOOL)preserveColorBaselines;
- (NSString *)amendedColorKey:(NSString *)baseKey;

- (void)useTransparencyDidChange;

- (void)performKeyBindingAction:(iTermKeyBindingAction *)action event:(nullable NSEvent *)event;

- (void)setColorsFromPresetNamed:(NSString *)presetName;

// Burys a session
- (void)bury;

// Undoes burying of a session.
- (void)disinter;

- (void)jumpToLocationWhereCurrentStatusChanged;
- (void)updateMetalDriver;
- (id)temporarilyDisableMetal;
- (void)drawFrameAndRemoveTemporarilyDisablementOfMetalForToken:(nullable id)token;

- (BOOL)willEnableMetal;
- (BOOL)metalAllowed:(out nullable iTermMetalUnavailableReason *)reason;
- (void)injectData:(NSData *)data;

// Call this when a session moves to a different tab or window to update the session ID.
- (void)didMoveSession;
- (void)didInitializeSessionWithName:(NSString *)name;
// Turn on the session-name title component (unless the profile uses a custom
// title or already shows the name) so a programmatically assigned name becomes
// visible in the tab title even when the profile's title shows only the job.
- (void)enableSessionNameTitleComponentIfPossible;

// Whether a program-set OSC 0/1/2 title should enable TemporarySessionName.
// Exposed for testing.
+ (BOOL)programOSCTitleShouldEnableTemporaryNameForComponents:(NSUInteger)components;
- (void)profileNameDidChangeTo:(nullable NSString *)name;
- (void)profileDidChangeToProfileWithName:(NSString *)name;
- (void)updateStatusBarStyle;
- (BOOL)checkForCyclesInSwiftyStrings;
- (void)applyAction:(iTermAction *)action;
- (BOOL)sessionModeConsumesEvent:(NSEvent *)event;
- (nullable Profile *)profileForSplit;
- (void)compose;
- (void)openComposerWithString:(nullable NSString *)text escaping:(iTermSendTextEscaping)escaping;
- (BOOL)closeComposer;
- (void)didChangeScreen:(CGFloat)scaleFactor;
- (void)addContentSubscriber:(id<iTermContentSubscriber>)contentSubscriber;
- (void)didFinishRestoration;
- (void)performActionForCapturedOutput:(CapturedOutput *)capturedOutput;
- (void)userInitiatedReset;
- (void)resetForRelaunch;
- (void)resetMode;
- (void)enclosingTabWillBeDeselected;
- (void)enclosingTabDidBecomeSelected;
- (void)copyTextFromBlockWithID:(NSString *)blockID;
- (void)runCommand:(nullable NSString *)command
       inDirectory:(nullable NSString *)directory
            onHost:(nullable NSString *)hostname
            asUser:(nullable NSString *)username;
- (BOOL)handleKeyDownWithBuckyBits:(NSEvent *)event;
- (BOOL)handleKeyUpWithBuckyBits:(NSEvent *)event;
- (BOOL)handleFlagsChangedWithBuckyBits:(NSEvent *)event;
- (CGFloat)desiredRightExtra;
+ (CGFloat)desiredRightExtraForProfile:(nullable Profile *)profile
                               session:(nullable PTYSession *)session;

// Portion of desiredRightExtra contributed by right-gutter panels (the rest
// is the timestamp-Adjacent reservation, if any). Used to position
// timestamps at the inner edge of the panel area instead of all the way at
// PTYTextView's right edge.
- (CGFloat)desiredPanelReservation;
+ (CGFloat)desiredPanelReservationForProfile:(nullable Profile *)profile
                                     session:(nullable PTYSession *)session;
- (void)showError:(NSString *)message suppressionKey:(NSString *)key identifier:(NSString *)identifier;
- (void)dismissAnnouncementWithIdentifier:(NSString *)identifier;
- (void)sync;
// Syncs the screen with the mutation thread without refreshing the textview.
- (VT100SyncResult)syncCheckingTriggers:(VT100ScreenTriggerCheckType)checkTriggers
                          resetOverflow:(BOOL)resetOverflow;
- (void)toggleSettingWithKey:(NSString *)key
                   isProfile:(BOOL)isProfile;
- (void)moveToolbarTo:(PTYSession *)destination;

#pragma mark - API

// Pure transformation: produces the protobuf cell style for a given screen_char_t
// and its iTermExternalAttribute. Exposed as a class method for unit testing.
+ (ITMCellStyle *)protoStyleForCharacter:(screen_char_t)c
                       externalAttributes:(nullable iTermExternalAttribute *)ea;

// Pure transformation: produces the text of a line plus its run-length-encoded
// code-point counts and cell styles. Exposed as a class method for unit testing.
+ (NSString *)stringForLine:(const screen_char_t *)screenChars
                     length:(int)length
                    eaIndex:(iTermExternalAttributeIndex * _Nullable)eaIndex
                  cppsArray:(NSMutableArray<ITMCodePointsPerCell *> *)cppsArray
                stylesArray:(NSMutableArray<ITMCellStyle *> *)styleArray;

- (nullable ITMGetBufferResponse *)handleGetBufferRequest:(ITMGetBufferRequest *)request;
- (void)handleGetPromptRequest:(ITMGetPromptRequest *)request
                    completion:(void (^)(ITMGetPromptResponse *response))completion;
- (void)handleListPromptsRequest:(ITMListPromptsRequest *)request
                      completion:(void (^)(ITMListPromptsResponse *response))completion;
- (ITMNotificationResponse *)handleAPINotificationRequest:(ITMNotificationRequest *)request
                                            connectionKey:(NSString *)connectionKey;

- (ITMSetProfilePropertyResponse_Status)handleSetProfilePropertyForAssignments:(NSArray<iTermTuple<NSString *, id> *> *)tuples
                                                            scriptHistoryEntry:(nullable iTermScriptHistoryEntry *)scriptHistoryEntry;

- (ITMGetProfilePropertyResponse *)handleGetProfilePropertyForKeys:(NSArray<NSString *> *)keys;

// Run a script-side function. Can include composition, references to variables.
// origin is used to show why the function was called and goes in the error's title. e.g., "Trigger".
- (void)invokeFunctionCall:(NSString *)invocation
                     scope:(iTermVariableScope *)scope
                    origin:(NSString *)origin;
// Makes parent's variables available as parentSession.*. Only parent's stableID is kept.
- (void)setParentSession:(nullable PTYSession *)parent;
// The stableID of the session this one was created from, or nil.
@property (nonatomic, readonly, nullable) NSString *parentSessionStableID;
- (void)setOrAppendComposerString:(nullable NSString *)string;

// Posts a notification for a tab status change if the status priority
// settings ask for one. Exposed so tests can observe which changes reach it.
- (void)maybePostTabStatusNotificationWithPreviousStatusText:(nullable NSString *)previousStatusText;

// Whether the profile asks to suppress alerts in the active session and this
// session is the one the user is looking at.
- (BOOL)notificationsSuppressed;

// Shows a notification about one OSC 7501 record. Exposed so tests can observe
// which record changes reach it.
- (void)postProgramStatusNotificationWithDescription:(NSString *)description;

// Testing only. The budget for a gateway's panes' unread output, and the session's tmux mode.
- (void)setTmuxOutputBudgetForTesting:(nullable iTermByteBudget *)budget;
- (void)setTmuxModeForTesting:(PTYSessionTmuxMode)tmuxMode;

@end

NS_ASSUME_NONNULL_END

