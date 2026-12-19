#import <Cocoa/Cocoa.h>
#import "iTermColorMap.h"
#import "iTermEncoderAdapter.h"
#import "iTermIntervalTreeObserver.h"
#import "iTermMetadata.h"
#import "HighlightTrigger.h"
#import "PTYAnnotation.h"
#import "PTYTextViewDataSource.h"
#import "PTYTriggerEvaluator.h"
#import "Trigger.h"
#import "ScreenCharArray.h"
#import "VT100ScreenDelegate.h"
#import "VT100ScreenProgress.h"
#import "VT100SyncResult.h"
#import "VT100Terminal.h"
#import "VT100Token.h"
#import "iTermRowContentIdentity.h"

@class iTermLoggingHelper;
@class DVR;
@class SCPPath;
@class iTermByteBudget;
@class iTermNotificationController;
@class iTermMark;
@class iTermStringLine;
@protocol CapturedOutputReading;
@protocol iTermTemporaryDoubleBufferedGridControllerReading;
@class LineBuffer;
@class LineBufferPosition;
@class IntervalTree;
@class PTYTask;
@protocol PortholeMarkReading;
@class VT100Grid;
@class VT100MutableScreenConfiguration;
@protocol VT100RemoteHostReading;
@class VT100ScreenMark;
@protocol VT100ScreenMarkReading;
@protocol VT100ScreenConfiguration;
@class VT100ScreenMutableState;
@class VT100Terminal;
@class iTermAsyncFilter;
@protocol iTermEchoProbeDelegate;
@class iTermExpect;
@protocol iTermFilterDestination;
@protocol iTermLargeContentProvider;
@protocol iTermMark;
@protocol iTermResilientCoordinateDataSource;
@class iTermSlownessDetector;
@class iTermTerminalContentSnapshot;
@class iTermTokenExecutor;

NS_ASSUME_NONNULL_BEGIN

// Key into dictionaryValue to get screen state.
extern NSString *const kScreenStateKey;

extern int kVT100ScreenMinColumns;
extern int kVT100ScreenMinRows;
extern const NSInteger VT100ScreenBigFileDownloadThreshold;

@interface VT100Screen : NSObject <
    PTYTextViewDataSource,
    PTYTriggerEvaluatorDataSource,
    iTermTriggerSession,
    iTermTriggerScopeProvider,
    iTermTriggerCallbackScheduler>

// Testing only. The mutable state runs on `queue` instead of the default (see
// -[VT100ScreenMutableState initWithSideEffectPerformer:]). `ownsQueue` says whether `queue` is
// for this session alone (from +[iTermGCD newMutationQueue]) or the queue every session shares.
- (instancetype)initWithMutationQueue:(dispatch_queue_t)queue ownsQueue:(BOOL)ownsQueue;

// Main queue. Call when the user presses a key, so the update reporting the echo isn't throttled.
- (void)expediteExecutorUpdate;

@property(nonatomic) BOOL terminalEnabled;
@property(atomic, weak, nullable) id<VT100ScreenDelegate> delegate;
@property(nonatomic, readonly) unsigned int maxScrollbackLines;
@property(nonatomic, readonly) BOOL unlimitedScrollback;
@property(nonatomic, readonly) BOOL useColumnScrollRegion;
@property(nonatomic, readonly) BOOL saveToScrollbackInAlternateScreen;
// Main thread only! Unlike all other state in VT100Screen, this one is never seen by the screen mutator.
@property(nonatomic, retain, nullable) DVR *dvr;
@property(nonatomic, assign) BOOL trackCursorLineMovement;
@property(nonatomic, readonly) BOOL appendToScrollbackWithStatusBar;
@property(nonatomic, readonly) VT100GridAbsCoordRange lastCommandOutputRange;
@property(nonatomic, readonly) BOOL shellIntegrationInstalled;  // Just a guess.
@property(nonatomic, readonly) NSIndexSet *animatedLines;
@property(nonatomic, readonly) VT100GridAbsCoord startOfRunningCommandOutput;
@property(nonatomic, readonly) int lineNumberOfCursor;
@property(nonatomic, readonly) NSSize viewSize;

// Main thread only. Advances each time a sync brings a change to the line
// buffer, a grid line, or the terminal state into the main thread's copy.
// Lets an observer that doesn't get the textview's dirty-rect callbacks (the
// companion app streaming a hidden session) tell whether anything changed,
// whichever sync brought it in.
@property(nonatomic, readonly) NSUInteger syncedContentChangeCount;

// Valid only if its x component is nonnegative.
// Gives the coordinate where the current command begins.
@property(nonatomic, readonly) VT100GridAbsCoord commandStartCoord;

// Assigning to `size` resizes the session and tty. Its contents are reflowed. The alternate grid's
// contents are reflowed, and the selection is updated. It is a little slow so be judicious.
@property(nonatomic, assign) VT100GridSize size;

@property(nonatomic, weak, nullable) id<iTermIntervalTreeObserver> intervalTreeObserver;

@property(nonatomic, retain, readonly) id<iTermColorMapReading> colorMap;
@property(nonatomic, readonly, nullable) id<iTermTemporaryDoubleBufferedGridControllerReading> temporaryDoubleBuffer;
@property(nonatomic, readonly, nullable) id<VT100ScreenConfiguration> config;
@property(nonatomic, readonly) long long fakePromptDetectedAbsLine;
@property(nonatomic, readonly) long long lastPromptLine;
@property(nonatomic, readonly) BOOL echoProbeIsActive;

@property (nonatomic, readonly) BOOL terminalSoftAlternateScreenMode;
@property (nonatomic, readonly) MouseMode terminalMouseMode;
@property (nonatomic, readonly) NSStringEncoding terminalEncoding;
@property (nonatomic, readonly) BOOL terminalSendReceiveMode;
@property (nonatomic, readonly, nullable) VT100Output *terminalOutput;
@property (nonatomic, readonly) BOOL terminalAllowPasteBracketing;
@property (nonatomic, readonly) BOOL terminalBracketedPasteMode;
@property (nonatomic, readonly, nullable) NSArray<NSNumber *> *terminalSendModifiers;
@property (nonatomic, readonly) VT100TerminalKeyReportingFlags terminalKeyReportingFlags;
@property (nonatomic, readonly) BOOL terminalLiteralMode;
@property (nonatomic, readonly) iTermEmulationLevel terminalEmulationLevel;
@property (nonatomic, readonly) BOOL terminalReportFocus;
@property (nonatomic, readonly) BOOL terminalReportKeyUp;
@property (nonatomic, readonly) BOOL terminalCursorMode;
@property (nonatomic, readonly) BOOL terminalKeypadMode;
@property (nonatomic, readonly) BOOL terminalReceivingFile;
@property (nonatomic, readonly) BOOL terminalMetaSendsEscape;
@property (nonatomic, readonly) BOOL terminalReverseVideo;
@property (nonatomic, readonly) BOOL terminalAlternateScrollMode;
@property (nonatomic, readonly) BOOL terminalAutorepeatMode;
@property (nonatomic, readonly) BOOL terminalSendResizeNotifications;
@property (nonatomic, readonly) int terminalCharset;
@property (nonatomic, readonly, nullable) NSDictionary *terminalState;

@property (nonatomic, readonly) BOOL sendingIsBlocked;

@property (nonatomic, readonly) BOOL isAtCommandPrompt;
@property (nonatomic, readonly) VT100ScreenMutableState *mutableState;  // for tests
@property (nonatomic, readonly) VT100ScreenState *immutableState;  // for tests
@property (nonatomic, readonly) VT100ScreenProgress progress;

// Data source for ResilientCoordinates that should track the screen's
// committed (main-thread) content across resize / scrollback / fold edits,
// e.g. global search results. Backed by the main-thread interval tree's RC
// pool, so coordinates bound to it observe the same resize / fold / clear
// broadcasts the on-screen marks do. Main thread only.
@property (nonatomic, readonly) id<iTermResilientCoordinateDataSource> resilientCoordinateDataSource;

// Indicates if line drawing mode is enabled for any character set, or if the current character set
// is not G0.
- (BOOL)allCharacterSetPropertiesHaveDefaultValues;

// Preserves the prompt, but erases screen and scrollback buffer.
- (void)clearBuffer;

- (iTermAsyncFilter *)newAsyncFilterWithDestination:(id<iTermFilterDestination>)destination
                                              query:(NSString *)query
                                               mode:(iTermFindMode)mode
                                           refining:(nullable iTermAsyncFilter *)refining
                                       absLineRange:(NSRange)absLineRange
                                           progress:(nullable void (^)(double))progress;

- (NSString *)compactLineDump;
- (NSString *)compactLineDumpWithHistory;
- (NSString *)compactLineDumpWithHistoryAndContinuationMarks;
- (NSString *)compactLineDumpWithDividedHistoryAndContinuationMarks;

// This is provided for testing only.
- (id<VT100GridReading>)currentGrid;

- (void)resetAnimatedLines;

- (nullable iTermStringLine *)stringLineAsStringAtAbsoluteLineNumber:(long long)absoluteLineNumber
                                                           startPtr:(long long *)startAbsLineNumber;

#pragma mark - Marks and notes

- (nullable id<VT100ScreenMarkReading>)lastMark;
- (nullable id<VT100ScreenMarkReading>)lastPromptMark;
- (nullable id<VT100ScreenMarkReading>)lastScreenMark;
- (nullable id<VT100ScreenMarkReading>)firstPromptMark;
- (nullable id<VT100ScreenMarkReading>)firstScreenMark;
- (nullable id<VT100RemoteHostReading>)lastRemoteHost;
- (nullable id<VT100ScreenMarkReading>)promptMarkWithGUID:(NSString *)guid;
- (nullable id<VT100ScreenMarkReading>)namedMarkWithGUID:(NSString *)guid;
- (BOOL)markIsValid:(iTermMark *)mark;
- (VT100GridRange)lineNumberRangeOfInterval:(nullable Interval *)interval;
- (VT100GridAbsCoordRange)absCoordRangeForInterval:(nullable Interval *)interval;
- (void)enumeratePromptsFrom:(nullable NSString *)maybeFirst
                          to:(nullable NSString *)maybeLast
                       block:(void (^ NS_NOESCAPE)(id<VT100ScreenMarkReading> mark))block;
// Enumerates prompt marks newest-first, stopping as soon as the block sets
// *stop. For bounded tail queries (e.g. "the last few commands") that would
// otherwise walk the entire mark history forward just to keep the suffix.
- (void)enumeratePromptsBackward:(void (^ NS_NOESCAPE)(id<VT100ScreenMarkReading> mark, BOOL *stop))block;
- (void)enumeratePortholes:(void (^ NS_NOESCAPE)(id<PortholeMarkReading> mark))block;

// These methods normally only return one object, but if there is a tie, all of the equally-positioned marks/notes are returned.

- (nullable NSArray<id<VT100ScreenMarkReading>> *)lastMarks;
- (nullable NSArray<id<VT100ScreenMarkReading>> *)firstMarks;
- (nullable NSArray<id<PTYAnnotationReading>> *)lastAnnotations;
- (nullable NSArray<id<PTYAnnotationReading>> *)firstAnnotations;

- (nullable NSArray *)marksOrNotesBefore:(nullable Interval *)location;
- (nullable NSArray *)marksOrNotesAfter:(nullable Interval *)location;

- (nullable NSArray *)marksBefore:(nullable Interval *)location;
- (nullable NSArray *)marksAfter:(nullable Interval *)location;

- (nullable id<VT100ScreenMarkReading>)screenMarkBefore:(nullable Interval *)location;

- (nullable NSArray *)annotationsBefore:(nullable Interval *)location;
- (nullable NSArray *)annotationsAfter:(nullable Interval *)location;

- (nullable id<VT100ScreenMarkReading>)commandMarkAtOrBeforeLine:(int)line;
- (nullable id<VT100ScreenMarkReading>)screenMarkAfterScreenMark:(nullable id<VT100ScreenMarkReading>)predecessor;
- (nullable id<VT100ScreenMarkReading>)promptMarkAfterScreenMark:(nullable id<VT100ScreenMarkReading>)predecessor;
- (nullable id<VT100ScreenMarkReading>)firstCommandMarkWithCommandInRange:(NSRange)absLineRange;
- (nullable id<VT100ScreenMarkReading>)lastCommandMarkWithCommandInRange:(NSRange)absLineRange;

- (BOOL)containsMark:(id<iTermMark>)mark;
- (void)clearToLastMark;

- (nullable NSString *)workingDirectoryOnLine:(int)line;
- (nullable id<VT100RemoteHostReading>)remoteHostOnLine:(int)line;
- (nullable id<VT100ScreenMarkReading>)lastCommandMark;  // last mark representing a command
- (nullable id<VT100ScreenMarkReading>)penultimateCommandMark;

// Sets the user-defined state of a captured output belonging to `mark`. Both are main-thread
// copies. The change goes through the interval tree so the mutation thread's copy matches and the
// next save sees it.
- (void)setState:(BOOL)state
ofCapturedOutput:(id<CapturedOutputReading>)capturedOutput
          inMark:(id<VT100ScreenMarkReading>)mark;

- (BOOL)encodeContents:(id<iTermEncoderAdapter>)encoder
          linesDropped:(int * _Nullable)linesDroppedOut
             unlimited:(BOOL)unlimited;

// WARNING: This may change the screen size! Use -restoreInitialSize to restore it.
// This is useful for restoring other stuff that depends on the screen having its original size
// such as selections.
- (void)restoreFromDictionary:(NSDictionary *)dictionary
     includeRestorationBanner:(BOOL)includeRestorationBanner
                   reattached:(BOOL)reattached
                    isArchive:(BOOL)isArchive
         largeContentProvider:(nullable id<iTermLargeContentProvider>)largeContentProvider;

// Uninitialize timestamps.
- (void)resetTimestamps;

- (void)enumerateLinesInRange:(NSRange)range block:(void (^)(int line, ScreenCharArray *, iTermImmutableMetadata, BOOL *))block;

- (void)enumerateObservableMarks:(void (^ NS_NOESCAPE)(iTermIntervalTreeObjectType, NSInteger, id<IntervalTreeObject>))block;
- (void)setColorsFromDictionary:(NSDictionary<NSNumber *, id> *)dict harmonize:(BOOL)harmonize;
- (void)setColor:(nullable NSColor *)color forKey:(int)key;
- (void)userDidPressReturn;
// Input (not a report) is about to be written to the pty.
- (void)inputWillBeWrittenToTask;

- (BOOL)shouldExpectPromptMarks;
- (BOOL)hasSeenPromptMark;
- (BOOL)shouldExpectWorkingDirectoryUpdates;

- (nullable NSString *)commandInRange:(VT100GridCoordRange)range;
// The text of the command being entered, or nil when there is no command range.
- (nullable NSString *)currentCommandText;
- (BOOL)haveCommandInRange:(VT100GridCoordRange)range;
- (VT100GridCoordRange)commandRange;
- (VT100GridCoordRange)extendedCommandRange;
// Joins threads and drops the last prompt mark's excluded subranges whose cells the shell has
// since erased or typed over (e.g., a right prompt hidden by a long command). Call before using
// the excluded subranges of a prompt whose command hasn't ended yet.
- (void)dropStaleExcludedSubrangesOfLastPromptMark;
- (void)injectData:(NSData *)data;
// Main queue. See -[VT100ScreenMutableState tmuxInputBudget].
- (void)setTmuxInputBudget:(iTermByteBudget * _Nullable)budget;

typedef NS_ENUM(NSUInteger, VT100ScreenTriggerCheckType) {
    VT100ScreenTriggerCheckTypeNone,
    VT100ScreenTriggerCheckTypePartialLines,
    VT100ScreenTriggerCheckTypeFullLines
};

- (VT100ScreenState *)switchToSharedState;
- (void)restoreState:(VT100ScreenState *)state;

- (VT100SyncResult)synchronizeWithConfig:(VT100MutableScreenConfiguration *)sourceConfig
                                  expect:(nullable iTermExpect *)maybeExpect
                           checkTriggers:(VT100ScreenTriggerCheckType)checkTriggers
                           resetOverflow:(BOOL)resetOverflow
                            mutableState:(VT100ScreenMutableState *)mutableState;
// As above. `afterConfig`, when not nil, runs once the configuration has been applied to the
// mutable state and before the state is copied for the main thread.
- (VT100SyncResult)synchronizeWithConfig:(VT100MutableScreenConfiguration *)sourceConfig
                                  expect:(nullable iTermExpect *)maybeExpect
                           checkTriggers:(VT100ScreenTriggerCheckType)checkTriggers
                           resetOverflow:(BOOL)resetOverflow
                            mutableState:(VT100ScreenMutableState *)mutableState
                     afterApplyingConfig:(void (^ _Nullable NS_NOESCAPE)(VT100ScreenMutableState *mutableState))afterConfig;
- (void)performBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100Terminal * _Nullable terminal,
                                                            VT100ScreenMutableState *mutableState,
                                                            id<VT100ScreenDelegate> _Nullable delegate))block;
- (void)performBlockWithJoinedThreadsReentrantSafe:(void (^ NS_NOESCAPE)(VT100Terminal * _Nullable terminal,
                                                                         VT100ScreenMutableState *mutableState,
                                                                         id<VT100ScreenDelegate> _Nullable delegate))block;
- (void)performLightweightBlockWithJoinedThreads:(void (^ NS_NOESCAPE)(VT100ScreenMutableState *mutableState))block;

// YES while one of this screen's side effects that doesn't pause token execution is running. Joining
// threads isn't allowed then.
@property (nonatomic, readonly) BOOL performingUnpausedSideEffect;

// Color escape sequences that change the profile. See EscapeSequenceColorState.swift. Main thread.
// Call -invalidateEscapeSequenceColorSnapshot after changing the session's profile, its original
// profile, or the colors it remembers for resets, other than in
// -screenApplyEscapeSequenceColorOperation:.
@property (nonatomic, readonly) NSInteger escapeSequenceColorGeneration;
- (void)invalidateEscapeSequenceColorSnapshot;
// Whether the mutation thread handled color escape sequences whose changes the main thread
// hasn't applied to the profile yet. Any thread.
@property(nonatomic, readonly) BOOL hasPendingEscapeSequenceColorOperations;
// Whether escape sequence color operations reached no delegate (and so not the profile) since the
// last call. Call when the session gets a delegate again.
- (BOOL)takeDroppedEscapeSequenceColorOperations;
- (void)mutateAsynchronously:(void (^)(VT100Terminal * _Nullable terminal,
                                       VT100ScreenMutableState *mutableState,
                                       id<VT100ScreenDelegate> _Nullable delegate))block;
// Like mutateAsynchronously: but leaves the session's mode alone. That one is
// for changes the user made, which also end copy mode and the like; this is for
// changes that follow from what the program printed.
- (void)mutateAsynchronouslyKeepingMode:(void (^)(VT100Terminal * _Nullable terminal,
                                                  VT100ScreenMutableState *mutableState,
                                                  id<VT100ScreenDelegate> _Nullable delegate))block;
- (void)setForegroundJobAncestorsForTriggerFiltering:(nullable NSArray<NSString *> *)ancestors;
- (void)beginEchoProbeWithBackspace:(nullable NSData *)backspace
                           password:(NSString *)password
                           delegate:(id<iTermEchoProbeDelegate>)echoProbeDelegate;
- (void)sendPasswordInEchoProbe;
- (void)setEchoProbeDelegate:(id<iTermEchoProbeDelegate>)echoProbeDelegate;
- (void)resetEchoProbe;
- (void)threadedReadTask:(char *)buffer length:(int)length;
// rawLogger, if not nil, gets the output as the parser consumes it.
- (void)threadedReadTask:(char *)buffer length:(int)length rawLogger:(nullable iTermLoggingHelper *)rawLogger;
// Bytes read from the task so far, for the flow control monitor's receive rate. Safe on any thread.
- (long long)bytesReceived;
// Any thread. Whether -threadedReadTask:length: would return without blocking.
- (BOOL)threadedHasTokenCapacity;
// Any thread. Runs `block` asynchronously on `queue` once there may be token capacity again.
- (void)threadedNotifyWhenTokenCapacityAvailableOnQueue:(dispatch_queue_t)queue block:(void (^)(void))block;
// Any thread. Logs why the token executor isn't making room, after `seconds` without any.
- (void)threadedLogTokenStallAfter:(NSTimeInterval)seconds;

- (void)destructivelySetScreenWidth:(int)width
                             height:(int)height
                       mutableState:(VT100ScreenMutableState *)mutableState;
- (NSDictionary<NSString *, NSString *> *)exfiltratedEnvironmentVariables:(nullable NSArray<NSString *> *)names;

// These record the state that should be restored when ssh ends.
- (void)restoreSavedState:(NSDictionary *)savedState;
- (nullable NSArray<id<VT100ScreenMarkReading>> *)namedMarks;
- (long long)startAbsLineForBlock:(NSString *)blockID;
- (VT100GridCoordRange)rangeOfOutputForCommandMark:(id<VT100ScreenMarkReading>)mark;
- (void)pauseAtNextPrompt:(nullable void (^)(void))paused;
- (long long)absLineNumberOfLastLineInLineBuffer;
- (iTermTerminalContentSnapshot *)snapshotForcingPrimaryGrid:(BOOL)forcePrimary;
- (LineBufferPosition *)positionForTailSearchOfScreen;
- (NSString *)intervalTreeDump;
- (NSString *)wordEndingAt:(VT100GridCoord)coord
                     range:(nullable VT100GridWindowedRange *)rangePtr;
- (NSString *)wordBefore:(VT100GridCoord)coord
additionalWordCharacters:(nullable NSString *)additionalWordCharacters
                   range:(nullable VT100GridWindowedRange *)rangePtr;

// Fire an event trigger action. Must be called on the main queue.
- (void)fireEventTrigger:(Trigger *)trigger
         capturedStrings:(NSArray<NSString *> *)capturedStrings
        useInterpolation:(BOOL)useInterpolation;

// Collision-free identity of the content of displayed line |line| (grid or
// scrollback), for keying the per-row draw cache.
- (iTermRowContentIdentity)contentIdentityForLine:(int)line;

// Returns the row and its content identity in a single pass (one block walk for a
// scrollback line), for the per-row draw cache's row build which needs both.
- (ScreenCharArray *)screenCharArrayForLine:(int)line
                            contentIdentity:(out iTermRowContentIdentity *)identity;

@end

NS_ASSUME_NONNULL_END
