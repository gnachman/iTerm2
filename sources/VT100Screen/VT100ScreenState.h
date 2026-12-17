//
//  VT100ScreenState.h
//  iTerm2SharedARC
//
//  Created by George Nachman on 12/10/21.
//
// All state from VT100Screen should eventually migrate here to facilitate a division between
// mutable and immutable code paths.

#import <Foundation/Foundation.h>

#import "IntervalTree.h"
#import "LineBuffer.h"
#import "iTermRowContentIdentity.h"
#import "PTYTriggerEvaluator.h"
#import "VT100Grid.h"
#import "VT100ScreenConfiguration.h"
#import "VT100ScreenProgress.h"
#import "VT100ScreenMark.h"
#import "VT100Terminal.h"
#import "iTermColorMap.h"
#import "iTermIntervalTreeObserver.h"
#import "iTermMark.h"
#import "iTermTemporaryDoubleBufferedGridController.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const kScreenStateKey;

extern NSString *const kScreenStateTabStopsKey;
extern NSString *const kScreenStateTerminalKey;
extern NSString *const kScreenStateLineDrawingModeKey;
extern NSString *const kScreenStateCurrentGridIsPrimaryKey;
extern NSString *const kScreenStateIntervalTreeKey;
extern NSString *const kScreenStateSavedIntervalTreeKey;
extern NSString *const kScreenStateCommandStartXKey;
extern NSString *const kScreenStateCommandStartYKey;
extern NSString *const kScreenStateNextCommandOutputStartKey;
extern NSString *const kScreenStateCursorVisibleKey;
extern NSString *const kScreenStateTrackCursorLineMovementKey;
extern NSString *const kScreenStateLastCommandOutputRangeKey;
extern NSString *const kScreenStateShellIntegrationInstalledKey;
extern NSString *const kScreenStateLastCommandMarkKey;
extern NSString *const kScreenStatePrimaryGridStateKey;
extern NSString *const kScreenStateAlternateGridStateKey;
extern NSString *const kScreenStatePromptStateKey;
extern NSString *const kScreenStateProtectedMode;
extern NSString *const kScreenStateExfiltratedEnvironmentKey;
extern NSString *const kScreenStateBlockStartAbsLineKey;
extern NSString *const kScreenStateKittyImageDrawsKey;
extern NSString *const kScreenStateProgressKey;
extern NSString *const kScreenStateOpenAidStackKey;

@class IntervalTree;
@class iTermKittyLineSet;
@class iTermMutableArrayOfWeakObjects;
@class iTermOrderEnforcer;
@class iTermResilientCoordinateRange;
@protocol iTermMarkCacheReading;
@class iTermMarkCache;
@protocol iTermBlockMarkReading;
@class VT100ScreenMutableState;
@protocol iTermImageMarkReading;

@protocol VT100ScreenState<NSObject>

@property (nullable, nonatomic, strong, readonly) NSString *printBuffer;

@property (nonatomic, readonly) NSTimeInterval lastBell;

// base64 value to copy to pasteboard, being built up bit by bit.
@property (nullable, nonatomic, strong, readonly) NSString *pasteboardString;

// All currently available marks and notes. Maps an interval of
//   (startx + absstarty * (width+1)) to (endx + absendy * (width+1))
// to an id<IntervalTreeObject>, which is either PTYNoteViewController or VT100ScreenMark.
@property (nonatomic, strong, readonly) id<IntervalTreeReading> intervalTree;

@property (nonatomic, strong, readonly) id<VT100GridReading> primaryGrid;
@property (nullable, nonatomic, strong, readonly) id<VT100GridReading> altGrid;
// Points to either primaryGrid or altGrid.
@property (nonatomic, strong, readonly) id<VT100GridReading> currentGrid;
// When a saved grid is swapped in, this is the live current grid.
@property (nonatomic, strong, readonly) id<VT100GridReading> realCurrentGrid;

// Holds notes on alt/primary grid (the one we're not in). The origin is the top-left of the
// grid.
@property (nullable, nonatomic, strong, readonly) id<IntervalTreeReading> savedIntervalTree;

// Cached copies of terminal attributes
@property (nonatomic, readonly) BOOL wraparoundMode;
@property (nonatomic, readonly) BOOL ansi;
@property (nonatomic, readonly) BOOL insert;

// This flag overrides maxScrollbackLines:
@property (nonatomic, readonly) BOOL unlimitedScrollback;

@property (nonatomic, readonly) int scrollbackOverflow;

// Location of the start of the current command, or (-1, -1) for none.
@property (nonatomic, readonly) VT100GridAbsCoord commandStartCoord;

// Maps an absolute line number to a VT100ScreenMark.
@property (nonatomic, strong, readonly) id<iTermMarkCacheReading> markCache;

// Max size of scrollback buffer
@property (nonatomic, readonly) unsigned int maxScrollbackLines;

@property (nonatomic, strong, readonly) NSSet<NSNumber *> *tabStops;

// Indicates which character set (they are represented by numbers) are in line-drawing mode.
// Valid charsets are in 0..<NUM_CHARSETS
@property (nonatomic, strong, readonly) NSSet<NSNumber *> *charsetUsesLineDrawingMode;

// For REP
@property (nonatomic, readonly) screen_char_t lastCharacter;
@property (nonatomic, readonly) BOOL lastCharacterIsDoubleWidth;
@property (nullable, nonatomic, strong, readonly) iTermExternalAttribute *lastExternalAttribute;

@property (nonatomic, readonly) BOOL saveToScrollbackInAlternateScreen;
@property (nonatomic, readonly) BOOL cursorVisible;
@property (nonatomic, readonly) BOOL shellIntegrationInstalled;
@property (nonatomic, readonly) VT100GridAbsCoordRange lastCommandOutputRange;

// Valid while at the command prompt only. Gives the range of the current prompt. Meaningful
// only if the end is not equal to the start.
@property(nonatomic, readonly) VT100GridAbsCoordRange currentPromptRange;

@property (nonatomic, readonly) VT100GridAbsCoord startOfRunningCommandOutput;
@property (nonatomic, readonly) VT100TerminalProtectedMode protectedMode;

// Initial size before calling -restoreFromDictionary… or -1,-1 if invalid.
@property (nonatomic, readonly) VT100GridSize initialSize;

// A rarely reset count of the number of lines lost to scrollback overflow. Adding this to a
// line number gives a unique line number that won't be reused when the linebuffer overflows.
@property (nonatomic, readonly) long long cumulativeScrollbackOverflow;

@property (nonatomic, strong, readonly) id<LineBufferReading> linebuffer;
@property (nonatomic, readonly) BOOL trackCursorLineMovement;
@property (nonatomic, readonly) BOOL appendToScrollbackWithStatusBar;
@property (nonatomic, readonly) iTermUnicodeNormalization normalization;
@property (nonatomic, weak, readonly) id<iTermIntervalTreeObserver> intervalTreeObserver;
// Note that the ivar for lastCommandMark *is* mutable because it is used as a cache.
@property (nullable, nonatomic, strong, readonly) id<VT100ScreenMarkReading> lastCommandMark;
@property (nullable, nonatomic, strong, readonly) id<VT100ScreenMarkReading> penultimateCommandMark;
@property (nonatomic, strong, readonly) id<iTermColorMapReading> colorMap;
@property (nonatomic, strong, readonly, nullable) id<iTermTemporaryDoubleBufferedGridControllerReading> temporaryDoubleBuffer;

// -2: Within command output (inferred)
// -1: Uninitialized
// >= 0: The line the prompt is at
@property (nonatomic, readonly) long long fakePromptDetectedAbsLine;

// Line where last prompt begain
@property (nonatomic, readonly) long long lastPromptLine;

// Did we get FinalTerm codes that report info about prompt? Used to decide if advanced paste
// can wait for prompts.
@property (nonatomic, readonly) BOOL shouldExpectPromptMarks;

// Whether this session has had a prompt mark, from Shell Integration or a trigger that detects
// prompts. Stays YES after the marks are removed. On restore it reflects the restored marks.
@property (nonatomic, readonly) BOOL hasSeenPromptMark;

// Did we get OSC 7 or shell integration working directory updates? Used to prevent window title
// triggered directory polling from overriding shell-provided directories.
@property (nonatomic, readonly) BOOL shouldExpectWorkingDirectoryUpdates;

@property (nonatomic, readonly) BOOL echoProbeIsActive;

// From VT100Terminal - no mutable equivalents provided.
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
@property (nonatomic, readonly) MouseMode terminalPreviousMouseMode;
@property (nonatomic, readonly) screen_char_t terminalForegroundColorCode;
@property (nonatomic, readonly) screen_char_t terminalBackgroundColorCode;
@property (nonatomic, readonly, nullable) NSDictionary *terminalState;
@property (nullable, nonatomic, copy, readonly) id<VT100ScreenConfiguration> config;
@property (nullable, nonatomic, strong, readonly) NSArray<iTermTuple<NSString *, NSString *> *> *exfiltratedEnvironment;
@property (nonatomic, readonly) NSDictionary *promptStateDictionary;
@property (nonatomic, readonly) iTermMutableArrayOfWeakObjects *namedMarks;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSNumber *> *blockStartAbsLine;
@property (nonatomic, readonly) NSInteger blocksGeneration;
@property (nonatomic, readonly, copy) NSArray<iTermKittyImageDraw *> *kittyImageDraws;
// The scrollback lines whose kitty Unicode placeholders name the images of the screen not in
// use, or nil when there is no alternate screen or the screen not in use has no virtual
// placement.
@property (nonatomic, readonly, nullable) iTermKittyLineSet *kittyPlaceholderLinesOfHiddenScreen;
@property (nonatomic, readonly) VT100ScreenProgress progress;
// OSC 133 aid stack — readonly view for the encoder. See VT100ScreenMutableState's
// openAidStack for the full invariant.
@property (nonatomic, readonly) NSArray<NSString *> *openAidStack;

@end

@protocol VT100ScreenMutableState<VT100ScreenState>
@property (nullable, nonatomic, strong, readwrite) NSMutableString *printBuffer;
@property (nonatomic, readwrite) NSTimeInterval lastBell;
@property (nullable, nonatomic, strong, readwrite) NSMutableString *pasteboardString;
@property (nonatomic, strong, readwrite) id<IntervalTreeReading> intervalTree;

@property (nonatomic, strong, readwrite) VT100Grid *primaryGrid;
@property (nullable, nonatomic, strong, readwrite) VT100Grid *altGrid;
@property (nonatomic, strong, readwrite) VT100Grid *currentGrid;
// When a saved grid is swapped in, this is the live current grid.
@property (nullable, nonatomic, strong, readwrite) VT100Grid *realCurrentGrid;
@property (nullable, nonatomic, strong, readwrite) id<IntervalTreeReading> savedIntervalTree;
@property (nonatomic, readwrite) BOOL wraparoundMode;
@property (nonatomic, readwrite) BOOL ansi;
@property (nonatomic, readwrite) BOOL insert;

// How many scrollback lines have been lost due to overflow. Periodically reset with
// -resetScrollbackOverflow.
@property (nonatomic, readwrite) int scrollbackOverflow;
@property (nonatomic, readwrite) VT100GridAbsCoord commandStartCoord;
@property (nonatomic, strong, readonly) iTermMarkCache *mutableMarkCache;
@property (nonatomic, readwrite) unsigned int maxScrollbackLines;
@property (nonatomic, strong, readwrite) NSMutableSet<NSNumber *> *tabStops;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *charsetUsesLineDrawingMode;
@property (nonatomic, readwrite) screen_char_t lastCharacter;
@property (nonatomic, readwrite) BOOL lastCharacterIsDoubleWidth;
@property (nullable, nonatomic, strong, readwrite) iTermExternalAttribute *lastExternalAttribute;
@property (nonatomic, readwrite) BOOL saveToScrollbackInAlternateScreen;
@property (nonatomic, readwrite) BOOL cursorVisible;
@property (nonatomic, readwrite) BOOL shellIntegrationInstalled;
@property (nonatomic, readwrite) VT100GridAbsCoordRange lastCommandOutputRange;
@property (nonatomic, readwrite) VT100GridAbsCoordRange currentPromptRange;
@property (nonatomic, readwrite) VT100GridAbsCoord startOfRunningCommandOutput;
@property (nonatomic, readwrite) VT100TerminalProtectedMode protectedMode;
@property (nonatomic, readwrite) VT100GridSize initialSize;
@property (nonatomic, readwrite) long long cumulativeScrollbackOverflow;
@property (nonatomic, strong, readwrite) LineBuffer *linebuffer;
@property (nonatomic, readwrite) BOOL trackCursorLineMovement;
@property (nonatomic, weak, readwrite) id<iTermIntervalTreeObserver> intervalTreeObserver;
@property (nullable, nonatomic, strong, readwrite) id<VT100ScreenMarkReading> lastCommandMark;
@property (nullable, nonatomic, strong, readwrite) iTermTemporaryDoubleBufferedGridController *temporaryDoubleBuffer;
@property (nonatomic, readwrite) long long fakePromptDetectedAbsLine;
@property (nonatomic, readwrite) long long lastPromptLine;
@property (nonatomic, readwrite) BOOL shouldExpectPromptMarks;
@property (nonatomic, readwrite) BOOL hasSeenPromptMark;
@property (nonatomic, readwrite) BOOL shouldExpectWorkingDirectoryUpdates;
@property (nullable, nonatomic, copy, readwrite) id<VT100ScreenConfiguration> config;
@property (nullable, nonatomic, strong, readwrite) NSArray<iTermTuple<NSString *, NSString *> *> *exfiltratedEnvironment;
@property (nonatomic, readwrite, copy) NSMutableDictionary<NSString *, NSNumber *> *blockStartAbsLine;
@property (nonatomic, readwrite) NSInteger blocksGeneration;
@property (nonatomic, copy, readwrite) NSArray<iTermKittyImageDraw *> *kittyImageDraws;
@property (nonatomic, strong, readwrite, nullable) iTermKittyLineSet *kittyPlaceholderLinesOfHiddenScreen;
@property (nonatomic, readwrite) VT100ScreenProgress progress;

@end

@interface VT100ScreenState: NSObject<
    PTYTriggerEvaluatorDataSource,
    VT100GridDelegate,
    VT100ScreenState,
    iTermTextDataSource>

// Collision-free identity of the content of displayed line |line| (grid or
// scrollback), for keying the per-row draw cache.
- (iTermRowContentIdentity)contentIdentityForLine:(int)line;

// Returns the row and its content identity in a single pass (one block walk for a
// scrollback line), for the per-row draw cache's row build which needs both.
- (ScreenCharArray *)screenCharArrayForLine:(int)line
                            contentIdentity:(out iTermRowContentIdentity *)identity;

// Always returns the main-thread pool guid even on
// VT100ScreenMutableState, where -rcGuid is overridden to return the
// mutation-thread uniqueIdentifier. Used by initWithState:predecessor:
// to copy the stable main-thread guid across snapshots, and by
// PTYSession's main-pool RC post sites to get the right guid without
// going through the protocol method.
@property (nonatomic, readonly) NSString *mainThreadPoolGuid;

- (instancetype)init NS_UNAVAILABLE;
// Returns whether anything that is drawn may have changed: the line buffer,
// a grid line, or the terminal state.
- (BOOL)mergeFrom:(VT100ScreenMutableState *)source;

#pragma mark - Grid

@property (nonatomic, readonly) int cursorY;
@property (nonatomic, readonly) int cursorX;
@property (nonatomic, readonly) int width;
@property (nonatomic, readonly) int height;
@property (nonatomic, readonly) BOOL cursorOutsideLeftRightMargin;
@property (nonatomic, readonly) BOOL cursorOutsideTopBottomMargin;

@property (nonatomic, readonly) int lineNumberOfCursor;

#pragma mark - Scollback

@property (nonatomic, readonly) int numberOfScrollbackLines;

#pragma mark - Combined Grid And Scrollback

@property (nonatomic, readonly) int numberOfLines;

- (iTermImmutableMetadata)metadataOnLine:(int)lineNumber;
- (nullable iTermBidiDisplayInfo *)bidiInfoForLine:(int)line;

// Like getLineAtIndex:withBuffer:, but uses dedicated storage for the result.
// This function is dangerous! It writes to an internal buffer and returns a
// pointer to it. Better to use getLineAtIndex:withBuffer:.
- (const screen_char_t * _Nullable)getLineAtIndex:(int)theIndex;
- (const screen_char_t *)getLineAtIndex:(int)theIndex withBuffer:(screen_char_t *)buffer;

- (iTermStringLine * _Nullable)stringLineAsStringAtAbsoluteLineNumber:(long long)absoluteLineNumber
                                                             startPtr:(long long *)startAbsLineNumber;

- (void)enumerateLinesInRange:(NSRange)range
                        block:(void (^)(int,
                                        ScreenCharArray *,
                                        iTermImmutableMetadata,
                                        BOOL *))block;

- (int)numberOfLinesDroppedWhenEncodingContentsIncludingGrid:(BOOL)includeGrid
                                                     encoder:(id<iTermEncoderAdapter>)encoder
                                              intervalOffset:(long long *)intervalOffsetPtr
                                                   unlimited:(BOOL)unlimited;

#pragma mark - Interval Tree

// WARNING - If you add any new APIs that return interval tree objects update VT100ScreenStateSanitizingAdapter

- (VT100GridCoordRange)coordRangeForInterval:(nullable Interval *)interval;
- (VT100GridAbsCoordRange)absCoordRangeForInterval:(nullable Interval *)interval;
- (VT100GridRange)lineNumberRangeOfInterval:(nullable Interval *)interval;
- (Interval *)intervalForGridCoordRange:(VT100GridCoordRange)range;
- (Interval *)intervalForGridAbsCoordRange:(VT100GridAbsCoordRange)range;
- (Interval *)intervalForGridAbsCoordRange:(VT100GridAbsCoordRange)absRange
                                     width:(int)width;

- (__kindof id<IntervalTreeImmutableObject> _Nullable)objectOnOrBeforeLine:(int)line ofClass:(Class)cls;
- (NSArray<id<IntervalTreeImmutableObject>> *)objectsOnLine:(int)line ofClass:(Class)cls;
- (NSArray<iTermTerminalButtonPlace *> *)buttonsInRange:(VT100GridRange)range;
- (VT100GridCoordRange)rangeOfBlockWithID:(nullable NSString *)blockID;
- (id<iTermBlockMarkReading> _Nullable)blockMarkWithID:(nullable NSString *)blockID;
// The block marks on absolute line `y`, by block ID, each covering the one line.
- (NSDictionary<NSString *, iTermRange *> * _Nullable)blockMarkDictionaryOnLine:(long long)y;
- (BOOL)haveFoldsInRange:(NSRange)absLineRange;
- (NSIndexSet *)foldsInRange:(VT100GridRange)gridRange;
- (NSArray<id<iTermFoldMarkReading>> *)foldMarksInRange:(VT100GridRange)range;
- (NSArray<id<iTermImageMarkReading>> *)imageMarksInRange:(VT100GridRange)range;
- (id<VT100ScreenMarkReading> _Nullable)firstCommandMarkWithCommandInRange:(NSRange)absLineRange;
- (id<VT100ScreenMarkReading> _Nullable)lastCommandMarkWithCommandInRange:(NSRange)absLineRange;

// WARNING - If you add any new APIs that return interval tree objects update VT100ScreenStateSanitizingAdapter

#pragma mark - Shell Integration

// WARNING - If you add any new APIs that return interval tree objects update VT100ScreenStateSanitizingAdapter

@property (nullable, nonatomic, readonly) id<VT100RemoteHostReading> lastRemoteHost;
@property (nullable, nonatomic, readonly) id<VT100ScreenMarkReading> lastPromptMark;
@property (nullable, nonatomic, readonly) id<VT100ScreenMarkReading> firstPromptMark;
@property (nullable, nonatomic, readonly) id<VT100ScreenMarkReading> firstScreenMark;
@property (nullable, nonatomic, readonly) id<VT100ScreenMarkReading> lastScreenMark;

// If at a shell prompt, this gives the range of the command being edited not past the cursor.
// If not at a prompt (no shell integration or command is running) this is -1,-1,-1,-1.
@property (nonatomic, readonly) VT100GridCoordRange commandRange;

// Like commandRange but goes past the cursor position if it's in the middle of a command.
@property (nonatomic, readonly) VT100GridCoordRange extendedCommandRange;

- (BOOL)haveCommandInRange:(VT100GridCoordRange)range;

// This is normally a id<VT100ScreenMarkReading>.
- (id<iTermMark> _Nullable)drawableMarkOnLine:(int)line;
- (id<VT100ScreenMarkReading> _Nullable)screenMarkOnLine:(int)line;
- (id<VT100ScreenMarkReading> _Nullable)commandMarkAt:(VT100GridCoord)coord
                                      mustHaveCommand:(BOOL)mustHaveCommand
                                                range:(out VT100GridWindowedRange * _Nullable)rangeOut;
- (id<VT100ScreenMarkReading> _Nullable)commandMarkAtOrBeforeLine:(int)line;
- (id<VT100ScreenMarkReading> _Nullable)promptMarkAfterScreenMark:(id<VT100ScreenMarkReading> _Nullable)predecessor;

// Like promptMarkAfterScreenMark:, but for use when computing the
// extent of one command. If `anchor` has an OSC 133 `aid=`, this
// skips any successor prompt mark whose `parentAid` chain leads back
// to `anchor.aid`, returning the next *sibling-or-shallower* prompt
// instead. The intent: for an outer `ssh localhost` mark, the
// successor used to bound its command range should be the prompt that
// appears AFTER ssh exits, not the inner remote shell's first prompt
// inside the ssh session. When `anchor.aid` is nil, behavior matches
// promptMarkAfterScreenMark: exactly.
- (id<VT100ScreenMarkReading> _Nullable)nextNonDescendantPromptMarkAfter:(id<VT100ScreenMarkReading> _Nullable)anchor;

- (id<VT100ScreenMarkReading> _Nullable)screenMarkAfterScreenMark:(id<VT100ScreenMarkReading> _Nullable)predecessor;
- (id<VT100ScreenMarkReading> _Nullable)screenMarkBeforeScreenMark:(id<VT100ScreenMarkReading>)successor;
- (NSArray<id<PTYAnnotationReading>> *)annotationsOnAbsLine:(long long)absLine;
- (id<iTermPathMarkReading>)pathMarkAt:(VT100GridCoord)coord;

- (NSString * _Nullable)commandInRange:(VT100GridCoordRange)range;
- (NSString * _Nullable)commandInRange:(VT100GridCoordRange)range maxLines:(int)maxLines;
// The text of the command being entered, or nil when there is no command range.
- (NSString * _Nullable)currentCommandText;

- (id<IntervalTreeImmutableObject> _Nullable)lastMarkMustBePrompt:(BOOL)wantPrompt class:(Class)theClass;

- (id<VT100RemoteHostReading> _Nullable)remoteHostOnLine:(int)line;

- (NSString * _Nullable)workingDirectoryOnLine:(int)line;
- (NSString * _Nullable)currentWorkingDirectory;
- (VT100GridCoordRange)rangeOfOutputForCommandMark:(id<VT100ScreenMarkReading>)mark;
// The lines holding the output in a half-open range from rangeOfOutputForCommandMark:.
- (VT100GridRange)lineRangeOfOutputForCoordRange:(VT100GridCoordRange)coordRange;

// WARNING - If you add any new APIs that return interval tree objects update VT100ScreenStateSanitizingAdapter

#pragma mark - Colors

- (int)colorMapKeyForTerminalColorIndex:(VT100TerminalColorIndex)n;

#pragma mark - Advanced Prefs

@property (nonatomic, readonly) BOOL terminalIsTrusted;

#pragma mark - Double Buffer

@property (nonatomic, readonly) iTermTemporaryDoubleBufferedGridController *unconditionalTemporaryDoubleBuffer;

- (void)performBlockWithSavedGrid:(void (^)(id<PTYTextViewSynchronousUpdateStateReading> _Nullable state))block;

#pragma mark - Development

- (NSString *)compactLineDumpWithHistoryAndContinuationMarksAndLineNumbers;
- (NSString *)compactLineDumpWithHistoryAndContinuationMarksAndLineNumbersAndIntervalTreeObjects;

#pragma mark - SSH State

- (NSDictionary *)savedState;

@end


NS_ASSUME_NONNULL_END
