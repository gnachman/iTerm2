//
//  TmuxGateway.h
//  iTerm
//
//  Created by George Nachman on 11/27/11.
//

#import <Cocoa/Cocoa.h>
#import "VT100GridTypes.h"
#import "WindowControllerInterface.h"

typedef NS_OPTIONS(int, kTmuxGatewayCommandOptions) {
    // Command may fail with an error and selector is still run but with nil
    // output.
    kTmuxGatewayCommandShouldTolerateErrors = (1 << 0),

    // Send NSData, not NSString, for output (allowing busted/partial utf-8
    // sequences).
    kTmuxGatewayCommandWantsData = (1 << 1),

    // If this exact command was sent and has been pending for a while, offer to detach.
    kTmuxGatewayCommandOfferToDetachIfLaggyDuplicate = (1 << 2),

    // With kTmuxGatewayCommandShouldTolerateErrors: tmux may refuse the command because of its
    // state, but should always be able to run it, so an error saying it couldn't (a parse error,
    // an unknown flag) is a bug in iTerm2 and is reported. Don't use this on commands that are
    // expected to fail that way, such as the phony command or probes for newer tmux features.
    kTmuxGatewayCommandReportMalformedCommandErrors = (1 << 3),

    // The selector is run with nil output, as for an error, when tmux will never answer:
    // sendCommand: refuses the command because detach was already sent or the connection is gone,
    // or the connection is lost before tmux finishes its reply and the gateway or its owner
    // calls failCommandsThatWillNeverBeAnswered. The selector may then run before sendCommand:
    // returns, or while the gateway or its session is disconnecting. Use it with
    // kTmuxGatewayCommandShouldTolerateErrors so that an error from tmux also reaches the
    // selector instead of ending the connection. When sendCommandList: refuses a list, it runs
    // no selector, whatever this flag says.
    kTmuxGatewayCommandFailIfNeverAnswered = (1 << 4)
};

@class TmuxController;
@class VT100Token;

extern NSString * const kTmuxGatewayErrorDomain;

@interface iTermTmuxSubscriptionHandle: NSObject
@property (nonatomic, readonly) BOOL isValid;
@end

@protocol TmuxGatewayDelegate <NSObject>

- (TmuxController *)tmuxController;
- (BOOL)tmuxUpdateLayoutForWindow:(int)windowId
                           layout:(NSString *)layout
                    visibleLayout:(NSString *)visibleLayout
                           zoomed:(NSNumber *)zoomed
                             only:(BOOL)only;
- (void)tmuxWindowAddedWithId:(int)windowId;
- (void)tmuxWindowClosedWithId:(int)windowId;
- (void)tmuxWindowRenamedWithId:(int)windowId to:(NSString *)newName;
- (void)tmuxHostDisconnected:(NSString *)dcsID;
- (void)tmuxWriteString:(NSString *)string;
- (void)tmuxReadTask:(NSData *)data windowPane:(int)wp latency:(NSNumber *)latency;
- (void)tmuxSessionChanged:(NSString *)sessionName
				 sessionId:(int)sessionId;
- (void)tmuxSessionsChanged;
- (void)tmuxWindowsDidChange;
- (void)tmuxSession:(int)sessionId renamed:(NSString *)newName;
- (VT100GridSize)tmuxClientSize;
- (NSInteger)tmuxNumberOfLinesOfScrollbackHistory;
- (void)tmuxSetSecureLogging:(BOOL)secureLogging;
- (void)tmuxPrintLine:(NSString *)line;
- (NSWindowController<iTermWindowController> *)tmuxGatewayWindow;
- (void)tmuxInitialCommandDidCompleteSuccessfully;
- (void)tmuxInitialCommandDidFailWithError:(NSString *)error;
- (void)tmuxCannotSendCharactersInSupplementaryPlanes:(NSString *)string windowPane:(int)windowPane;
- (void)tmuxDidOpenInitialWindows;
- (void)tmuxDoubleAttachForSessionGUID:(NSString *)sessionGUID;
- (NSString *)tmuxOwningSessionGUID;
// Identifies the connection this gateway's tmux server is reached over, for pane addressing.
//
// nil means this Mac. Non-nil is the clientUniqueID of the SSH-integration conductor the gateway
// session runs over, which names one ssh connection. A pane address ($TMUX) collected on some
// machine is only comparable with a server on that same machine: socket paths are byte-identical
// across hosts sharing a uid, and pids collide freely, so without this a remote address could
// match a local server by coincidence. The comparison is by connection rather than by host, which
// only works because tmuxGatewayIT2ClientRecord steers a pane's it2 call onto the connection that
// attached most recently. See TmuxPaneLocator.
- (NSString *)tmuxGatewayOriginIdentifier;

// What `it2` in one of this server's panes needs to reach iTerm2 over this gateway's connection.
// The controller publishes it as a per-client user option on the server (see
// TmuxController's advertiseIT2Client), where it2 looks before its own environment: a pane's own
// copy is frozen when the server starts and names a connection that a reattach from elsewhere,
// or an iTerm2 relaunch, may have replaced. {sock, nonce} over SSH integration, {suite}
// otherwise, nil when there is nothing to advertise yet. Keep the keys in step with it2.py and
// it2cli's TmuxOwnership.swift, which read them.
- (NSDictionary<NSString *, NSString *> *)tmuxGatewayIT2ClientRecord;
- (BOOL)tmuxGatewayShouldForceDetach;
- (void)tmuxGatewayDidTimeOutDuringInitialization:(BOOL)duringInitialization;
- (void)tmuxActiveWindowPaneDidChangeInWindow:(int)windowID toWindowPane:(int)paneID;
- (void)tmuxSessionWindowDidChangeTo:(int)windowID;
- (void)tmuxWindowPaneDidPause:(int)wp notification:(BOOL)notification;
- (void)tmuxSessionPasteDidChange:(NSString *)pasteBufferName;
// Client tracking for OSC query support (tmux 3.6+)
- (void)tmuxClientSessionChanged:(NSString *)clientName;
- (void)tmuxClientDetached:(NSString *)clientName;
// Called once the server version is known. mayOmit is YES only for tmux 1.8, which could send
// %exit inside a %begin/%end block; the delegate forwards it to the parser so a %exit line inside
// a block from a newer server is treated as response data. See VT100TmuxParser.
- (void)tmuxServerMayOmitEndGuardBeforeExit:(BOOL)mayOmit;
@end

typedef NS_ENUM(NSInteger, ControlCommand) {
    CONTROL_COMMAND_OUTPUT,
    CONTROL_COMMAND_LAYOUT_CHANGE,
    CONTROL_COMMAND_WINDOWS_CHANGE,
    CONTROL_COMMAND_NOOP
};

@interface TmuxGateway : NSObject

// Should all protocol-level input be logged to the gateway's session?
@property(nonatomic, assign) BOOL tmuxLogging;
@property(nonatomic, readonly) NSWindowController<iTermWindowController> *window;
@property(nonatomic, weak) id<TmuxGatewayDelegate> delegate;
@property(nonatomic, retain) NSDecimalNumber *minimumServerVersion;
@property(nonatomic, retain) NSDecimalNumber *maximumServerVersion;
@property(nonatomic, assign) BOOL acceptNotifications;
@property(nonatomic, readonly) NSString *dcsID;
@property(nonatomic, readonly) BOOL detachSent;
@property(nonatomic, readonly) BOOL isTmuxUnresponsive;
@property(nonatomic) BOOL pauseModeEnabled;
@property(nonatomic, copy) NSString *newline;

- (instancetype)initWithDelegate:(id<TmuxGatewayDelegate>)delegate dcsID:(NSString *)dcsID NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

- (BOOL)versionAtLeastDecimalNumberWithString:(NSString *)string;

// Whether tmux's error text for a command means it couldn't run the command at all (iTerm2 sent a
// bad command) rather than refusing it because of the server's state.
+ (BOOL)errorIndicatesMalformedCommand:(NSString *)error;
// YES until the server is known to be 1.9 or later. See the delegate method of the same name.
- (BOOL)serverMayOmitEndGuardBeforeExit;

// Returns any unconsumed data if tmux mode is exited.
// The token must be TMUX_xxx.
- (void)executeToken:(VT100Token *)token;

// Pause/unpause token execution. While paused, tokens are queued and
// drained when unpaused. Used to prevent tmux layout changes from
// mutating split view subviews during an NSSplitView divider drag.
- (void)pauseTokenExecution;
- (void)unpauseTokenExecution;

- (void)sendCommand:(NSString *)command
     responseTarget:(id)target
   responseSelector:(SEL)selector;

// flags is one of the kTmuxGateway... constants.
- (void)sendCommand:(NSString *)command
     responseTarget:(id)target
   responseSelector:(SEL)selector
     responseObject:(id)obj
              flags:(int)flags;

// Send a guarded command: a single `if -F` whose two branches are each exactly one command (see
// TmuxWorkgroupCommands). tmux replies with two blocks, the `if` and then the branch it ran. The
// target gets the branch's reply, or nil if the branch failed or the `if` itself failed (e.g. its
// -t target is gone), in which case no branch ran. Errors are tolerated.
- (void)sendGuardedCommand:(NSString *)command
            responseTarget:(id)target
          responseSelector:(SEL)selector
            responseObject:(id)obj;

- (void)sendCommandList:(NSArray *)commandDicts;
// Set initial to YES when notifications should be accepted after the last
// command gets a response.
- (void)sendCommandList:(NSArray *)commandDicts initial:(BOOL)initial;
- (void)abortWithErrorMessage:(NSString *)message title:(NSString *)title;
- (void)abortWithErrorMessage:(NSString *)message;

// Use this to compose a command list for sendCommandList:.
// flags is one of the kTmuxGateway... constants.
- (NSDictionary *)dictionaryForCommand:(NSString *)command
                        responseTarget:(id)target
                      responseSelector:(SEL)selector
                        responseObject:(id)obj
                                 flags:(int)flags;

- (void)sendKeys:(NSString *)string toWindowPane:(int)windowPane;

// Send a single keystroke to a window pane by tmux key name (e.g. @"C-j",
// @"S-Enter"). tmux re-encodes it with input_key per the pane's own key mode
// and extended-keys-format, matching what a native (non -CC) tmux client
// produces. The name is quoted for tmux's command parser.
- (void)sendKeyName:(NSString *)name toWindowPane:(int)windowPane;

// YES if the server is new enough (tmux 3.2+) that send-keys by name is
// re-encoded through extended-keys rather than collapsed by legacy input_key.
- (BOOL)serverSupportsExtendedKeys;

// YES if the server encodes every key for the pane's own mode, including the Kitty
// keyboard protocol, so every keystroke should be sent to it by name. See
// iTermTmuxControlModeKeyName.
- (BOOL)serverEncodesAllKeys;
- (void)detach;
- (void)forceDetach;

// Call this when the connection is over, or when the gateway is about to be dropped, so that
// nothing will read tmux's replies any more.
// Runs the selector of each pending command sent with kTmuxGatewayCommandFailIfNeverAnswered with
// nil output, at most once per command, and leaves every other command as it is. Calling this
// again does nothing for a command already answered this way.
- (void)failCommandsThatWillNeverBeAnswered;
- (void)doubleAttachDetectedForSessionGUID:(NSString *)sessionGuid;
- (BOOL)havePendingCommandEqualTo:(NSString *)command;

// target is %N, @N, %* (every pane), @* (every window) or empty (the session). Before 3.7, tmux
// keeps checking subscriptions after a detaching client has left its session but before it has
// closed its connection, and a check then crashes the server for %* and @*, and for the session
// when the format comes out differently with no session (as #{pane_id} does). Use %* and @* only
// with a server that sends JSON layouts, which is 3.8 or later.
- (iTermTmuxSubscriptionHandle *)subscribeToFormat:(NSString *)format
                                            target:(NSString *)target
                                             block:(void (^)(NSString *, NSArray<NSString *> *))block;
- (void)unsubscribe:(iTermTmuxSubscriptionHandle *)handle;
- (BOOL)supportsSubscriptions;
// Follows every window's layout through a subscription, for changes tmux sends no %layout-change
// for. Each change reaches the delegate as a layout change. Call it only once the server is known
// to send JSON layouts: before 3.7, tmux crashes if a client with an every-window subscription
// detaches at the wrong moment.
- (void)subscribeToWindowLayouts;
- (void)enableWritesAfterDelay;
// Cancels a pending -enableWritesAfterDelay and drops what was waiting to be written, e.g. when a
// restored gateway turns out not to be talking to tmux.
- (void)cancelDelayedWritesAndDiscardQueue;

@end
