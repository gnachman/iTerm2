//
//  VT100ScreenMutableState+TerminalDelegate.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 1/13/22.
//

#import "VT100ScreenMutableState.h"
#import "VT100Terminal.h"

NS_ASSUME_NONNULL_BEGIN

@interface VT100ScreenMutableState (TerminalDelegate)<VT100TerminalDelegate>

// A progress state reported the way OSC 9;4 reports one: sets the screen's progress and tells the
// delegate the program said so, which is what an expiring status listens for. Used by the status
// API on behalf of a program that reports through hooks but never emits the protocol itself.
- (void)setProgressFromProtocol:(VT100ScreenProgress)progress;

// Hides a progress bar that OSC 9;4 put up if nothing has changed it since: generation is the
// progressGeneration that report made and progress is what it set. Does nothing otherwise.
- (void)expireProgressFromProtocol:(VT100ScreenProgress)progress generation:(NSInteger)generation;

// Is the user editing a command at a prompt? True after terminalCommandDidStart and before
// terminalCommandDidEnd.
- (BOOL)enteringCommand;

// Call after the main thread loads colors from its profile into the color map. Puts back the colors
// of escape sequences whose changes haven't reached the profile yet. See EscapeSequenceColorState.
- (void)restorePendingEscapeSequenceColors;

// Pauses token execution, runs the block on the main thread, and gives the mutation thread a new
// snapshot for handling color escape sequences without pausing before it unpauses. For a block
// that changes the profile's colors or the colors remembered for resets. See
// EscapeSequenceColorState.swift.
- (void)addPausedEscapeSequenceColorSideEffect:(void (^)(id<VT100ScreenDelegate> delegate))block
                                          name:(NSString *)name;

@end

NS_ASSUME_NONNULL_END
