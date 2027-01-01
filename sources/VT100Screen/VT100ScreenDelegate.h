#import <Cocoa/Cocoa.h>
#import "iTermColorMap.h"
#import "PTYTextViewDataSource.h"
#import "VT100ScreenProgress.h"
#import "VT100Terminal.h"
#import "VT100TerminalDelegate.h"
#import "VT100Token.h"

@protocol iTermWidthSavingMark;

typedef NS_ENUM(NSInteger, iTermLinesShiftedReason) {
    iTermLinesShiftedReasonFold,
    iTermLinesShiftedReasonUnfold,
    iTermLinesShiftedReasonPortholeAdded,
    iTermLinesShiftedReasonPortholeRemoved,
    iTermLinesShiftedReasonPortholeResized
};

@class ParsedSSHOutput;
@class iTermCommandOutput;
@protocol Porthole;
@class Trigger;
@protocol VT100RemoteHostReading;
@protocol VT100ScreenMarkReading;
@class VT100Screen;
@class VT100ScreenMutableState;
@class iTermProgramStatusReport;
@class iTermBackgroundCommandRunnerPool;
@class iTermColorMap;
@class iTermConductorRecovery;
@class iTermEscapeSequenceColorOperation;
@class iTermEscapeSequenceColorSnapshot;
@protocol iTermMark;
@class iTermSelection;
@protocol iTermObject;
@protocol iTermOrderedToken;
@class VT100ScreenState;
@class VT100ScreenConfiguration;
@class VT100MutableScreenConfiguration;
@class VT100SavedColorsSlot;

@interface VT100ScreenTokenExecutorUpdate: NSObject

@property (nonatomic, readonly) NSInteger estimatedThroughput;
@property (nonatomic, readonly) NSInteger numberOfBytesExecutedTotal;
@property (nonatomic, readonly) NSInteger numberOfBytesExecutedExcludingInBandSignaling;
@property (nonatomic, readonly) BOOL inputHandled;

@end

@protocol iTermTriggerSideEffectExecutor<NSObject>
- (void)triggerSideEffectShowCapturedOutputToolNotVisibleAnnouncementIfNeeded;
- (void)triggerSideEffectShowShellIntegrationRequiredAnnouncement;
- (void)triggerSideEffectDidCaptureOutput;
- (void)triggerSideEffectLaunchCoprocessWithCommand:(NSString * _Nonnull)command
                                         identifier:(NSString * _Nullable)identifier
                                             silent:(BOOL)silent
                                       triggerTitle:(NSString * _Nonnull)triggerTitle;
- (void)triggerSideEffectPostUserNotificationWithMessage:(NSString * _Nonnull)message;
- (void)triggerSideEffectStopScrollingAtLine:(long long)absLine;
- (void)triggerSideEffectOpenPasswordManagerToAccountName:(NSString * _Nullable)accountName;
- (void)triggerSideEffectRunBackgroundCommand:(NSString * _Nonnull)command
                                         pool:(iTermBackgroundCommandRunnerPool * _Nonnull)pool;
- (void)triggerWriteTextWithoutBroadcasting:(NSString * _Nonnull)text;
- (void)triggerSideEffectShowAlertWithMessage:(NSString * _Nonnull)message
                                    rateLimit:(iTermRateLimitedUpdate * _Nonnull)rateLimit
                                      disable:(void (^ _Nonnull)(void))disable;
- (iTermVariableScope * _Nonnull)triggerSideEffectVariableScope;
- (void)triggerSideEffectSetTitle:(NSString * _Nonnull)newName;
- (void)triggerSideEffectInvokeFunctionCall:(NSString * _Nonnull)invocation
                              withVariables:(NSDictionary * _Nonnull)temporaryVariables
                                   captures:(NSArray<NSString *> * _Nonnull)captureStringArray
                                    trigger:(Trigger * _Nonnull)trigger;
- (void)triggerSideEffectSetValue:(id _Nullable)value
                 forVariableNamed:(NSString * _Nonnull)name;
- (void)triggerSideEffectCurrentDirectoryDidChange:(NSString * _Nonnull)newPath;
- (void)triggerSideEffectShowCapturedOutputTool;
- (void)triggerSessionSetBufferInput:(BOOL)shouldBuffer;
- (void)triggerSideEffectEnterWorkgroupWithIdentifier:(NSString * _Nonnull)workgroupUniqueIdentifier;
- (void)triggerSideEffectExitWorkgroupLeaderOnly:(BOOL)leaderOnly;
- (void)triggerSideEffectSetSessionSpecificProfileBool:(BOOL)value
                                                forKey:(NSString * _Nonnull)profileKey;

@end

typedef NS_ENUM(NSUInteger, VT100ScreenWorkingDirectoryPushType) {
    // We polled for the working directory for a really sketchy reason, such as the user pressing enter.
    VT100ScreenWorkingDirectoryPushTypePull,
    // We received an unreliable signal that we should poll, such as an OSC title change.
    VT100ScreenWorkingDirectoryPushTypeWeakPush,
    // Got a control sequence giving the current directory. Completely trustworthy.
    VT100ScreenWorkingDirectoryPushTypeStrongPush
};

// How a reported working directory is known to be on this machine.
typedef NS_ENUM(NSUInteger, VT100ScreenWorkingDirectoryLocality) {
    // It might be a remote path that looks local (e.g., an OSC 7 without a machineID).
    VT100ScreenWorkingDirectoryLocalityUnverified,
    // The report proved it came from this machine (an OSC 7 machineID matching ours), so the
    // directory is as good as a poll of the local shell.
    VT100ScreenWorkingDirectoryLocalityVerifiedReport,
    // It came from polling the local shell. The tracker records polls as they finish, so it
    // needn't record this one again.
    VT100ScreenWorkingDirectoryLocalityLocalPoll
};

@protocol VT100ScreenDelegate <NSObject, iTermImmutableColorMapDelegate, iTermObject, iTermTriggerSideEffectExecutor>

// Screen contents have become dirty and should be redrawn right away.
- (void)screenNeedsRedraw;

// Schedule a refresh soon but not immediately.
- (void)screenScheduleRedrawSoon;

// Update window title, tab colors, and redraw view.
- (void)screenUpdateDisplay:(BOOL)redraw;

// Redraw the find on page view because search results may have been lost.
- (void)screenRefreshFindOnPageView;

// Called when the screen's size changes.
- (void)screenSizeDidChangeWithNewTopLineAt:(int)newTop;

// Called when the screen and terminal's attributes are reset
- (void)screenDidReset;

// Present the warning that the AcceptOSC7 advanced setting is silently breaking
// shell integration, and offer to turn it back on. The screen has already decided
// that a warning is warranted and spent the once-per-app-run token, so
// implementations should just present.
- (void)screenDidReceiveOSC7WhileDisabled;

// Terminal can change title
- (BOOL)screenAllowTitleSetting;

// Called after text was added to the current line. Can be used to check triggers. `encoding` is the
// terminal's encoding when the text arrived, which may differ from the main thread's copy if it
// changed since the last sync.
- (void)screenDidAppendStringToCurrentLine:(NSString * _Nonnull)string
                               isPlainText:(BOOL)plainText
                                foreground:(screen_char_t)fg
                                background:(screen_char_t)bg
                                  atPrompt:(BOOL)atPrompt
                                  encoding:(NSStringEncoding)encoding
                                  colorMap:(id<iTermColorMapReading> _Nullable)colorMap;

- (void)screenDidAppendAsciiDataToCurrentLine:(NSData * _Nonnull)asciiData
                                   foreground:(screen_char_t)fg
                                   background:(screen_char_t)bg
                                     atPrompt:(BOOL)atPrompt
                                     colorMap:(id<iTermColorMapReading> _Nullable)colorMap;

- (void)screenRevealComposerWithPrompt:(NSArray<ScreenCharArray *> * _Nonnull)prompt;
// Like -screenRevealComposerWithPrompt: but for a prompt the shell redrew while the user was
// entering a command at it, so the text in the composer is kept.
- (void)screenRevealComposerForRedrawnPrompt:(NSArray<ScreenCharArray *> * _Nonnull)prompt;
- (void)screenDidBecomeAutoComposerEligible;
- (void)screenDismissComposer;
- (void)screenAppendStringToComposer:(NSString * _Nonnull)string;

// Change the cursor's appearance.
- (void)screenSetCursorBlinking:(BOOL)blink;
- (BOOL)screenCursorIsBlinking;
- (void)screenSetCursorType:(ITermCursorType)type;

- (void)screenGetCursorType:(ITermCursorType * _Nonnull)cursorTypeOut
                   blinking:(BOOL * _Nonnull)blinking;

- (void)screenResetCursorTypeAndBlink;

typedef NS_ENUM(NSUInteger, PTYSessionResizePermission) {
    PTYSessionResizePermissionAllowed,
    PTYSessionResizePermissionDenied,
    PTYSessionResizePermissionDeniedInactive,
};

// Returns if the screen is permitted to resize the window.
- (PTYSessionResizePermission)screenShouldInitiateWindowResize;

// The delegate should resize the screen to the given size.
- (void)screenResizeToWidth:(int)width height:(int)height;
- (void)screenSetSize:(VT100GridSize)proposedSize;
- (void)screenSetPointSize:(NSSize)proposedSize;

// Sets the window title.
- (void)screenSetWindowTitle:(NSString * _Nonnull)title;

// Returns the current window title.
- (NSString * _Nullable)screenWindowTitle;

// Returns the session's "icon title", which is just its name.
- (NSString * _Nonnull)screenIconTitle;

// Sets the session's name.
- (void)screenSetIconName:(NSString * _Nonnull)name;
- (void)screenSetSubtitle:(NSString * _Nonnull)subtitle;

// Returns the session's current name
- (NSString * _Nonnull)screenName;

// Returns if the window is full-screen.
- (BOOL)screenWindowIsFullscreen;

// Delegate should move the window's top left point to the given screen coordinate.
- (void)screenMoveWindowTopLeftPointTo:(NSPoint)point;

// Delegate should set the window's frame to the given global AppKit coordinate
// rect (points).
- (void)screenSetWindowFrame:(NSRect)frame;

// If flag is set, the window should be miniaturized; otherwise, deminiaturize.
- (void)screenMiniaturizeWindow:(BOOL)flag;

// If flag is set, bring the window to front; if not, move to back.
- (void)screenRaise:(BOOL)flag;

// Set the proxy icon of current session window.
- (void)screenSetPreferredProxyIcon:(NSString * _Nullable)value;

// Returns if the window is miniaturized.
- (BOOL)screenWindowIsMiniaturized;

// Send input to the task.
- (void)screenSendReportData:(NSData * _Nonnull)data;
- (void)screenDidSendAllPendingReports;

// Send tmux-aware OSC 4 color report (for tmux 3.6+)
- (void)screenSendTmuxOSC4Report:(NSData * _Nonnull)data;

// Returns the visible frame of the display the screen's window is in.
- (NSRect)screenWindowScreenFrame;

// Returns the frame of the window this screen is.
- (NSRect)screenWindowFrame;

// Returns the rect in the view that is currently visible.
- (NSSize)screenSize;

// If the flag is set, push the current window title onto a stack; otherwise push the icon title.
- (void)screenPushCurrentTitleForWindow:(BOOL)flag;

// If the flag is set, pop the current window title from the stack; otherwise pop the icon title.
- (void)screenPopCurrentTitleForWindow:(BOOL)flag completion:(void (^ _Nonnull)(void))completion;

// Returns the screen's number (in practice, this is the tab's number that cmd-N switches to).
- (int)screenNumber;

// Returns the window's index.
- (int)screenWindowIndex;

// Returns the tab's index.
- (int)screenTabIndex;

// Returns the pane's index.
- (int)screenViewIndex;

// Requests that tmux integration mode begin.
- (void)screenStartTmuxModeWithDCSIdentifier:(NSString * _Nonnull)dcsID;

// Handle a line of input in tmux mode in the token's string.
- (void)screenHandleTmuxInput:(VT100Token * _Nonnull)token;

// Returns if ambiguous characters are treated as fullwidth.
- (BOOL)screenShouldTreatAmbiguousCharsAsDoubleWidth;

- (void)screenActivateBellAudibly:(BOOL)audibleBell
                          visibly:(BOOL)flashBell
                    showIndicator:(BOOL)showBellIndicator
                            quell:(BOOL)quell;

// Request that a string be sent for printing.
- (void)screenPrintStringIfAllowed:(NSString * _Nonnull)printBuffer
                        completion:(void (^ _Nonnull)(void))completion;

// Request that the currently visible area of the screen be sent for printing.
- (void)screenPrintVisibleAreaIfAllowed;

// Returns if iTermTabContentsChanged notifications should be published when the view is updated.
- (BOOL)screenShouldSendContentsChangedNotification;

// PTYTextView deselect
- (void)screenRemoveSelection;
// Every line from `absY` on was removed, except that the text of the lines from `keptFrom` through
// `keptThrough` (or none when `keptFrom` is -1) was put back `movedUpBy` lines higher.
- (void)screenDidClearFromAbsoluteLineToEnd:(long long)absY
                        keepingAbsLinesFrom:(long long)keptFrom
                                    through:(long long)keptThrough
                                  movedUpBy:(long long)movedUpBy;
// `regionAbsTop` is the absolute line number of the region's top row, computed on the mutation
// thread because lines may have scrolled into history since the main thread's last sync.
- (void)screenMoveSelectionUpBy:(int)n
                       inRegion:(VT100GridRect)region
                   regionAbsTop:(long long)regionAbsTop;

- (void)screenResetTailFind;

// Selection range. nil for a session without a text view, as after
// -[PTYSession hardStop].
- (iTermSelection * _Nullable)screenSelection;

// Returns the size in pixels of a single cell.
- (NSSize)screenCellSize;

// Remove highlights of search results.
- (void)screenClearHighlights;

// Scrollback buffer deleted
- (void)screenDidClearScrollbackBuffer;

// Called when the mouse reporting mode changes.
- (void)screenMouseModeDidChange;

// An image should be flashed over the view.
- (void)screenFlashImage:(NSString * _Nonnull)identifier;

// Bounce the dock. Set request to false to cancel.
- (void)screenRequestAttention:(VT100AttentionRequestType)request;
- (void)screenDidTryToUseDECRQCRA;
// Called after an app read screen contents with DECRQCRA, which it may only do if the user allowed it.
- (void)screenDidUseDECRQCRA;

- (void)screenDisinterSession;

// Polls for the working directory. reportedChange means the shell reported a directory change
// without saying where (e.g., an empty CurrentDir), which is a strong push.
- (void)screenGetWorkingDirectoryForReportedChange:(BOOL)reportedChange
                                        completion:(void (^ _Nonnull)(NSString * _Nullable workingDirectory))completion;

// Show/hide the cursor.
- (void)screenSetCursorVisible:(BOOL)visible;

- (void)screenSetHighlightCursorLine:(BOOL)highlight;
- (void)screenClearCapturedOutput;

// Only called if the trackCursorLineMovement property is set.
- (void)screenCursorDidMoveToLine:(int)line;

// Returns if there is a view.
- (BOOL)screenHasView;

// Save the current scroll position
- (void)screenSaveScrollPosition;
- (void)screenDidAddMark:(id<iTermMark> _Nonnull)mark
                   alert:(BOOL)alert
              completion:(void (^ _Nonnull)(void))completion;
- (void)screenPromptDidStartAtLine:(int)line;
// `command` is the text in the command range when the prompt ended, `cursor` where the cursor was,
// `workingDirectory` the directory on the prompt's last line and `encoding` the terminal's encoding,
// all captured on the mutation thread because the main thread's copy of that state may be from
// before this prompt.
- (void)screenPromptDidEndWithMark:(id<VT100ScreenMarkReading> _Nonnull)mark
                           command:(NSString * _Nullable)command
                            cursor:(VT100GridAbsCoord)cursor
                  workingDirectory:(NSString * _Nullable)workingDirectory
                          encoding:(NSStringEncoding)encoding;

// Called for OSC 133;A / 133;P with a non-initial `k=` attribute
// (secondary/continuation/right/unknown). The receiver should NOT treat this
// as a new prompt for mark navigation, prompt subscriptions, or the prompt
// state machine; the only required side effect is unblocking any paste-with-
// wait-for-prompt operation currently waiting on the next prompt-start.
- (void)screenPromptOfNonInitialKindDidStart:(VT100PromptKind)kind
    NS_SWIFT_NAME(screenPromptOfNonInitialKindDidStart(_:));

- (void)screenStealFocus;

- (void)screenSetProfileToProfileNamed:(NSString * _Nonnull)value;
- (void)screenSetPasteboard:(NSString * _Nonnull)value;
- (void)screenDidAddNote:(id<PTYAnnotationReading> _Nonnull)note focus:(BOOL)focus visible:(BOOL)visible;
- (void)screenDidAddPorthole:(id<Porthole> _Nonnull)porthole;

- (void)screenCopyBufferToPasteboard;
- (void)screenAppendDataToPasteboard:(NSData * _Nonnull)data;

- (void)screenWillReceiveFileNamed:(NSString * _Nonnull)name
                            ofSize:(NSInteger)size
                      preconfirmed:(BOOL)preconfirmed;
- (void)screenDidFinishReceivingFile;
- (void)screenDidFinishReceivingInlineFile;
// Call confirm if you want to give the user the chance to cancel the download.
- (void)screenDidReceiveBase64FileData:(NSString * _Nonnull)data
                               confirm:(void (^ _Nonnull NS_NOESCAPE)(NSString * _Nonnull name,
                                                                      NSInteger lengthBefore,
                                                                      NSInteger lengthAfter))confirm;
- (void)screenFileReceiptEndedUnexpectedly;

- (void)screenRequestUpload:(NSString * _Nonnull)args
                 completion:(void (^ _Nonnull)(void))completion;

- (void)screenSetCurrentTabColor:(NSColor * _Nullable)color;
- (void)screenSetTabColorRedComponentTo:(CGFloat)color;
- (void)screenSetTabColorGreenComponentTo:(CGFloat)color;
- (void)screenSetTabColorBlueComponentTo:(CGFloat)color;
- (void)screenSetColor:(NSColor * _Nullable)color
            profileKey:(NSString * _Nullable)profileKey;

// Binds a color setting to an expression (for example "colors.ansi.yellow") so
// it tracks the live palette. profileKey is the base color key (KEY_BADGE_COLOR,
// KEY_TAB_COLOR, an ANSI key, etc.).
- (void)screenSetColorBinding:(NSString * _Nonnull)expression
                forProfileKey:(NSString * _Nonnull)profileKey;
- (void)screenResetColorWithColorMapKey:(int)key
                            profileKey:(NSString * _Nonnull)profileKey
                                  dark:(BOOL)dark;

// What the mutation thread needs to handle color escape sequences without pausing, taken from the
// session's profile and the colors it remembers for resets. See EscapeSequenceColorState.swift.
// Called from a paused side effect. Nil if the delegate doesn't support it.
- (iTermEscapeSequenceColorSnapshot * _Nullable)screenEscapeSequenceColorSnapshot;

// Makes a change to the profile and the remembered colors that the mutation thread already made
// to its snapshot and color map. Called from an unpaused side effect, so it must not join threads.
- (void)screenApplyEscapeSequenceColorOperation:(iTermEscapeSequenceColorOperation * _Nonnull)operation
    NS_SWIFT_NAME(screenApplyEscapeSequenceColorOperation(_:));

- (void)screenSelectColorPresetNamed:(NSString * _Nonnull)name;

// viaSSHIntegration describes the cause of the host change: YES means it came
// from the SSH/conductor integration layer (today, only the conductor-unhook
// restore), NO means shell-integration host reporting (OSC/trigger). It is not
// a statement about whether the host is remote. Its only effect is to suppress
// the shell-integration host-change side effects (terminal-state reset and the
// key-mapping host stack), which a deliberate restore must not run.
- (void)screenCurrentHostDidChange:(id<VT100RemoteHostReading> _Nonnull)host
                               pwd:(NSString * _Nullable)workingDirectory
                 viaSSHIntegration:(BOOL)viaSSHIntegration;
- (void)screenCurrentDirectoryDidChangeTo:(NSString * _Nullable)newPath
                               remoteHost:(id<VT100RemoteHostReading> _Nullable)remoteHost;

// Poll for the local working directory and update lastLocalDirectory only.
// Does not affect the interval tree, shell history, or path variable.
// Used when OSC 7/shell integration is providing directory updates but we still
// want to track the local directory for session restoration.
- (void)screenPollLocalDirectoryOnly;

- (void)screenDidReceiveCustomEscapeSequenceWithParameters:(NSDictionary<NSString *, NSString *> * _Nonnull)parameters
                                                   payload:(NSString * _Nonnull)payload;
- (void)screenReportVariableNamed:(NSString * _Nonnull)name;
- (void)screenReportCapabilities;

// FinalTerm stuff
- (void)screenCommandDidChangeTo:(NSString * _Nonnull)command
                        atPrompt:(BOOL)atPrompt
                      hadCommand:(BOOL)hadCommand
                     haveCommand:(BOOL)haveCommand;

- (void)screenDidExecuteCommand:(NSString * _Nullable)command
                       absRange:(VT100GridAbsCoordRange)range
                         onHost:(id<VT100RemoteHostReading> _Nullable)host
                    inDirectory:(NSString * _Nullable)directory
                           mark:(id<VT100ScreenMarkReading> _Nullable)mark
               keyReportingFlags:(VT100TerminalKeyReportingFlags)keyReportingFlags
                         paused:(BOOL)paused;
// keyReportingFlags is the key reporting flag state as of when the FTCS D token
// was processed on the mutation thread. Pass it explicitly rather than reading
// the live value later: by the time this side effect runs, a shell like Fish
// 4.x may have already re-enabled key reporting for its next prompt, which
// would otherwise look like an app that left key reporting stuck on. See 13015.
//
// `output` is the command's output as of the FTCS D token, captured on the mutation thread because
// the main thread's copy of the screen may be missing the last of it or, by the time observers read
// it, have scrolled the start of it off. It is nil when there is no mark or nothing consumes the
// output (see iTermCommandOutput.hasConsumersForSessionReferences:).
- (void)screenCommandDidExitWithCode:(int)code
                    keyReportingFlags:(VT100TerminalKeyReportingFlags)keyReportingFlags
                                 mark:(id<VT100ScreenMarkReading> _Nullable)maybeMark
                               output:(iTermCommandOutput * _Nullable)output;
// Failed to run the command (e.g., syntax error). `output` is captured as above.
- (void)screenCommandDidAbortWithOutput:(iTermCommandOutput * _Nullable)output
                                command:(NSString *_Nonnull)command
                                   mark:(id<VT100ScreenMarkReading> _Nonnull)mark;

- (void)screenLogWorkingDirectoryOnAbsoluteLine:(long long)absLine
                                     remoteHost:(id<VT100RemoteHostReading> _Nullable)remoteHost
                                  withDirectory:(NSString * _Nullable)directory
                                       pushType:(VT100ScreenWorkingDirectoryPushType)pushType
                                       locality:(VT100ScreenWorkingDirectoryLocality)locality
                                       accepted:(BOOL)accepted;

- (void)screenSuggestShellIntegrationUpgrade;
- (void)screenDidDetectShell:(NSString * _Nonnull)shell;
// Every ShellIntegrationVersion report, including one that names no shell.
- (void)screenDidReportShellIntegrationVersion:(NSInteger)version shell:(NSString * _Nullable)shell;

- (void)screenSetBackgroundImageFile:(NSString * _Nonnull)filename;
- (void)screenSetBadgeFormat:(NSString * _Nonnull)theFormat;
- (void)screenSetUserVar:(NSString * _Nonnull)kvp;
// See terminalDidReportCloneState:connectionDepth:.
- (void)screenDidReportCloneState:(NSString * _Nonnull)payload connectionDepth:(int)depth;
- (void)screenSetProfileProperties:(NSDictionary * _Nonnull)dict;

- (BOOL)screenShouldReduceFlicker;
- (NSInteger)screenUnicodeVersion;
- (void)screenSetUnicodeVersion:(NSInteger)unicodeVersion;
// `absLineOfCursor` is the cursor's absolute line when the label was set, which the main thread's
// copy of the screen may not know yet.
- (void)screenSetLabel:(NSString * _Nonnull)label
                forKey:(NSString * _Nonnull)keyName
       absLineOfCursor:(long long)absLineOfCursor;
- (void)screenPushKeyLabels:(NSString * _Nonnull)value;
- (void)screenPopKeyLabels:(NSString * _Nonnull)value;
- (void)screenSendModifiersDidChange;
- (void)screenKeyReportingFlagsDidChange:(BOOL)wholeValueReplaced;

// iTerm2 reset the key reporting mode itself. See terminalDidResetKeyReportingLocally.
- (void)screenDidResetKeyReportingLocally;

- (void)screenTerminalAttemptedPasteboardAccess;
- (void)screenReportFocusWillChangeTo:(BOOL)reportFocus;
- (void)screenReportPasteBracketingWillChangeTo:(BOOL)bracket;
- (void)screenDidReceiveLineFeedAtLineBufferGeneration:(long long)lineBufferGeneration;
- (void)screenSoftAlternateScreenModeDidChangeTo:(BOOL)enabled
                                showingAltScreen:(BOOL)showing;
- (void)screenReportKeyUpDidChange:(BOOL)reportKeyUp;
- (BOOL)screenConfirmDownloadNamed:(NSString * _Nonnull)name canExceedSize:(NSInteger)limit;
- (BOOL)screenConfirmDownloadAllowed:(NSString * _Nonnull)name
                                size:(NSInteger)size
                       displayInline:(BOOL)displayInline
                         promptIfBig:(BOOL * _Nonnull)promptIfBig;
- (void)screenAskAboutClearingScrollback;
// Called after a control sequence cleared scrollback, which it may only do if the user allowed it.
- (void)screenDidClearScrollbackWithPermission;
- (VT100GridRange)screenRangeOfVisibleLines;
- (void)screenDidResize;
- (NSString * _Nullable)screenStringForKeypressWithCode:(unsigned short)keycode
                                                  flags:(NSEventModifierFlags)flags
                                             characters:(NSString * _Nonnull)characters
                            charactersIgnoringModifiers:(NSString * _Nonnull)charactersIgnoringModifiers;
- (void)screenDidAppendImageData:(NSData * _Nonnull)data;
- (void)screenAppendScreenCharArray:(ScreenCharArray * _Nonnull)array
                           metadata:(iTermImmutableMetadata)metadata
               lineBufferGeneration:(long long)lineBufferGeneration;
- (void)screenApplicationKeypadModeDidChange:(BOOL)mode;
- (void)screenRestoreColorsFromSlot:(VT100SavedColorsSlot * _Nonnull)slot;
- (void)screenOfferToDisableTriggersInInteractiveApps:(NSString * _Nonnull)stats;
- (void)screenDidUpdateReturnCodeForMark:(id<VT100ScreenMarkReading> _Nonnull)mark
                              remoteHost:(id<VT100RemoteHostReading> _Nullable)remoteHost;
- (void)screenCopyStringToPasteboard:(NSString * _Nonnull)string;
- (void)screenReportPasteboard:(NSString * _Nonnull)pasteboard completion:(void (^ _Nonnull)(void))completion;
- (void)screenPostUserNotification:(NSString * _Nonnull)string rich:(BOOL)rich;
// Called while joined. Don't let `mutableState` escape.
- (void)screenSync:(VT100ScreenMutableState * _Nonnull)mutableState;
- (void)screenUpdateCommandUseWithGuid:(NSString * _Nonnull)screenmarkGuid
                                onHost:(id<VT100RemoteHostReading> _Nullable)lastRemoteHost
                         toReferToMark:(id<VT100ScreenMarkReading> _Nonnull)screenMark;

- (void)screenExecutorDidUpdate:(VT100ScreenTokenExecutorUpdate * _Nonnull)update;
- (VT100ScreenState * _Nonnull)screenSwitchToSharedState;
// Nullable because -[VT100ScreenMutableState reallyPerformBlockWithJoinedThreads:delegate:topmost:]
// passes what messaging a nil delegate for -screenSwitchToSharedState returned, nil, when a joined
// block runs before the screen has a delegate (as in -[PTYSession initSynthetic:]). An implementer
// only runs with a delegate, and then gets the non-nil state it returned.
- (void)screenRestoreState:(VT100ScreenState * _Nullable)state;
- (VT100MutableScreenConfiguration * _Nonnull)screenConfiguration;
- (void)screenSyncExpect:(VT100ScreenMutableState * _Nonnull)mutableState;
- (void)screenConvertAbsoluteRange:(VT100GridAbsCoordRange)range
              toTextDocumentOfType:(NSString * _Nullable)type
                          filename:(NSString * _Nullable)filename
                         forceWide:(BOOL)forceWide;
- (void)screenDidHookSSHConductorWithToken:(NSString * _Nonnull)token
                                  uniqueID:(NSString * _Nonnull)uniqueID
                                  boolArgs:(NSString * _Nonnull)boolArgs
                                   sshargs:(NSString * _Nonnull)sshargs
                                     dcsID:(NSString * _Nonnull)dcsID
                               parentDepth:(int)parentDepth
                                savedState:(NSDictionary * _Nonnull)savedState;
// The conductor hooked but its parameters could not be decoded. The remote conductor
// is waiting for commands and must be told to quit.
- (void)screenDidFailToParseSSHConductorHookWithToken:(NSString * _Nonnull)token
                                             uniqueID:(NSString * _Nonnull)uniqueID
                                                dcsID:(NSString * _Nonnull)dcsID
                                          parentDepth:(int)parentDepth
                                           savedState:(NSDictionary * _Nonnull)savedState;
- (void)screenDidReadSSHConductorLine:(NSString * _Nonnull)string depth:(int)depth;
// depth is the nesting depth of the conductor whose hook ended.
// dcsID names the hook that ended, if known.
- (void)screenDidUnhookSSHConductorWithDCSID:(NSString * _Nullable)dcsID depth:(int)depth;
- (void)screenDidBeginSSHConductorCommandWithIdentifier:(NSString * _Nonnull)identifier
                                                  depth:(int)depth;

- (void)screenDidEndSSHConductorCommandWithIdentifier:(NSString * _Nonnull)identifier
                                                 type:(NSString * _Nonnull)type
                                               status:(uint8_t)status
                                                depth:(int)depth;
- (void)screenHandleSSHSideChannelOutput:(NSString * _Nonnull)string
                                     pid:(int32_t)pid
                                 channel:(uint8_t)channel
                                   depth:(int)depth;
- (void)screenDidReadRawSSHData:(NSData * _Nonnull)data;
- (void)screenDidReadSSHPaneOutput:(NSData * _Nonnull)data pid:(int)pid depth:(int)depth;
- (void)screenDidTerminateSSHProcess:(int)pid code:(int)code depth:(int)depth;
- (void)screenHandleIT2:(NSString * _Nullable)string depth:(int)depth;
- (void)screenWillBeginSSHIntegration;
// it2ssh on this Mac started in this session, but SSH Integration is off because the terminal
// isn't trusted, so the connection will never finish setting up.
- (void)screenDidRefuseSSHIntegrationForLocalIt2ssh;
// `injectShellIntegration` is NO when it2ssh was run with --no-shell-integration (si=0).
// `nonce` goes to conductor.sh in place of `token`, which only says whether it2ssh ran here,
// and conductor.sh repeats it in its hook.
- (void)screenBeginSSHIntegrationWithToken:(NSString * _Nonnull)token
                                     nonce:(NSString * _Nonnull)nonce
                                  uniqueID:(NSString * _Nonnull)uniqueID
                                 encodedBA:(NSString * _Nonnull)encodedBA
                                   sshArgs:(NSString * _Nonnull)sshArgs
                    injectShellIntegration:(BOOL)injectShellIntegration;
- (NSInteger)screenEndSSH:(NSString * _Nonnull)uniqueID;
- (NSString * _Nullable)screenSSHLocation;
// Returns NO if the connection's framer output must not start recovery because the
// connection was abandoned.
- (BOOL)screenBeginFramerRecovery:(int)parentDepth;
// Returns true when recovery completes
- (iTermConductorRecovery * _Nullable)screenHandleFramerRecoveryString:(NSString * _Nonnull)string;
- (void)screenFramerRecoveryDidFinish;
- (void)screenDidResynchronizeSSH;
- (void)screenEnsureDefaultMode;
- (void)screenWillSynchronize;
- (void)screenDidSynchronize;
- (void)screenOpenURL:(NSURL * _Nullable)url completion:(void (^ _Nonnull)(void))completion;
- (void)screenReportIconTitle;
- (void)screenReportWindowTitle;
- (void)screenSetPointerShape:(NSString * _Nonnull)pointerShape;

// OSC 72: one escape sequence of the Kitty drag-and-drop protocol. `content` is
// the raw content after "72;" (colon-separated metadata plus an optional base64
// payload). Delivered on the main thread.
- (void)screenDidReceiveKittyDragAndDrop:(NSString * _Nonnull)content;

// Called when lines are inserted or removed (fold/unfold/porthole resize).
// delta is positive when lines are inserted, negative when removed.
// mark is the fold mark or porthole mark associated with the change, or nil.
// reason indicates what caused the shift.
// replacedRange is the absolute line range that was replaced (before the shift).
// converter takes a VT100GridCoord relative to the start of the replaced range
// in the old layout and returns the corresponding coord in the new layout.
// Returns (-1,-1) if the coord can't be converted.
- (void)screenDidShiftLinesAtAbsLine:(long long)absLine
                                  by:(long long)delta
                                mark:(id<iTermWidthSavingMark> _Nullable)mark
                              reason:(iTermLinesShiftedReason)reason
                       replacedRange:(NSRange)replacedRange
                           converter:(VT100GridCoord (^ _Nonnull)(VT100GridCoord))converter;
- (void)screenStatPath:(NSString * _Nonnull)path
                 queue:(dispatch_queue_t _Nonnull)queue
            completion:(void (^ _Nonnull)(int32_t, const struct stat * _Nonnull))completion;
- (void)screenStartWrappedCommand:(NSString * _Nonnull)command channel:(NSString * _Nonnull)uid;
- (void)screenExecDidFail;
- (BOOL)screenOffscreenCommandLineShouldBeVisibleForCurrentCommand;
- (void)screenUpdateBlock:(NSString * _Nonnull)blockID action:(iTermUpdateBlockAction)action;
- (void)screenResizeResilientCoordinates:(VT100GridAbsCoord(^ _Nonnull)(VT100GridAbsCoord))convert;

// Same as -screenResizeResilientCoordinates: but for the saved
// interval tree's RC pool. The delegate should post on the saved-tree
// MAIN guid (distinct from the primary main pool guid). Called once
// per resize, AFTER the primary broadcast. `convert` is built against
// the alt-screen linebuffer so it correctly resolves alt-content
// marks that currently live in the saved tree.
- (void)screenResizeResilientCoordinatesForSavedTree:(VT100GridAbsCoord(^ _Nonnull)(VT100GridAbsCoord))convert
                                                guid:(NSString * _Nonnull)savedTreeMainGuid;

- (void)screenSetTabStatus:(VT100TabStatusUpdate * _Nonnull)status;

// The program reported its status through OSC 7501. Reports that arrived
// together are delivered together, in order, already coalesced (see
// iTermProgramStatusReportBatch).
- (void)screenReportProgramStatusReports:(NSArray<iTermProgramStatusReport *> * _Nonnull)reports
    NS_SWIFT_NAME(screenReportProgramStatusReports(_:));

// A reset cleared the tab status. OSC 7501 records survive every reset but RIS
// (see screenRemoveProgramStatusRecords), so they are shown again.
- (void)screenDidClearTabStatusForReset;

// A full reset (RIS, or one the user asked for) removes every OSC 7501 record.
- (void)screenRemoveProgramStatusRecords;

// OSC 7577 (Program Resume Protocol). `body` is unverified; the session checks it against its
// token. Resets never remove resume records (the spec forbids it).
- (void)screenReportProgramResume:(NSString * _Nonnull)body
    NS_SWIFT_NAME(screenReportProgramResume(_:));

// A reset of any kind stopped the progress bar. OSC 7501 records that survive
// the reset put theirs back. The generation is
// VT100ScreenMutableState.progressGeneration as of the reset.
- (void)screenProgressWasResetWithGeneration:(NSInteger)generation;

// The program used the progress protocol (OSC 9;4) to report the state of an
// operation. Unlike the screen's progress property, which also changes when
// the terminal is reset, this fires only for what the program itself said, so
// it can be trusted to mean that an operation the program announced has
// started or ended. The generation is VT100ScreenMutableState.progressGeneration
// as of the report.
- (void)screenProgressProtocolDidReportProgress:(VT100ScreenProgress)progress
                                     generation:(NSInteger)generation;

// A restored session brought back the progress bar it was showing when it was
// saved. Nothing has reported it since, so it may be stale. The generation is
// VT100ScreenMutableState.progressGeneration as of the restore.
- (void)screenProgressWasRestored:(VT100ScreenProgress)progress
                       generation:(NSInteger)generation;

@end
